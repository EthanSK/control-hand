import AppKit
import ControlHandCore
import Observation
import SwiftUI

// Floating volume knobs: while a hand twist is actually changing volume, a small knob floats in
// a top corner of Ethan's main screen. Left hand (YouTube) sits top left and right hand
// (Spotify) top right, matching `VolumeTarget(hand:)`. Each knob appears on the first volume
// step of a twist, stays while that twist is engaged, and fades out shortly after it ends.
// Everything it shows comes from AppModel's existing volume status, dial angles and volume
// replies; it never decides or sends volume changes itself. — Claude Opus 5.5

/// Pure timing rules for when each floating knob is visible and which way it's turning, kept
/// separate from AppKit so the tests can drive it with synthetic times. — Claude Opus 5.5
struct FloatingKnobActivity: Equatable {
    /// How long a knob stays after its last step or the end of its twist.
    static let linger: TimeInterval = 1.2
    /// How long the up/down arrow keeps showing after the latest step.
    static let directionHold: TimeInterval = 0.6

    struct Knob: Equatable {
        /// True once this engaged twist has sent at least one step. Holding an open palm still
        /// (engaged, but no steps yet) doesn't show the knob: it isn't changing volume.
        var hasStepped = false
        var lastActive = -Double.infinity
        var lastStep = -Double.infinity
        /// +1 raised, -1 lowered by the latest step.
        var direction = 0
        var outputResult: VolumeOutputResult?
    }

    private var video = Knob()
    private var spotify = Knob()

    subscript(target: VolumeTarget) -> Knob {
        target == .video ? video : spotify
    }

    /// Call once per processed camera frame. `step` is the volume step sent on this frame, if
    /// any; a nonzero delta only exists while that target's twist is engaged.
    mutating func update(status: VolumeHandStatus, step: (target: VolumeTarget, delta: Int)?, at now: TimeInterval) {
        for target in [VolumeTarget.video, .spotify] {
            var knob = self[target]
            // `.checking` is the gesture's brief grace period after an unclear frame; the same
            // twist resumes from it. Bug fixed 2026-12-07: ending the twist on any non-engaged
            // frame reset `hasStepped`, so Ethan's frequent engaged → checking → engaged blips
            // (seen on the left hand) faded the knob out mid-twist until another step landed.
            let isSameTwist = status == .engaged(target) || status == .checking(target)
            // The twist only counts as over once the knob has faded: a short tracking loss
            // (even a full reset and re-acquire of the same hand) carries on while it's still
            // on screen, but a fresh engagement after that must step again to show it.
            if now - knob.lastActive >= Self.linger { knob.hasStepped = false }
            if let step, step.target == target, step.delta != 0 {
                // Ethan's current volume is the player's readback (40% to 45% shows 45%).
                // A new twist waits for its own reply because the player may have changed. — GPT-6.2 Sol
                if !knob.hasStepped { knob.outputResult = nil }
                knob.hasStepped = true
                knob.lastStep = now
                knob.direction = step.delta > 0 ? 1 : -1
            }
            if isSameTwist && knob.hasStepped { knob.lastActive = now }
            set(knob, for: target)
        }
    }

    mutating func recordOutputResult(_ result: VolumeOutputResult, for target: VolumeTarget, at now: TimeInterval) {
        guard result != .cancelled, isVisible(target, at: now) else { return }
        var knob = self[target]
        knob.outputResult = result
        set(knob, for: target)
    }

    func isVisible(_ target: VolumeTarget, at now: TimeInterval) -> Bool {
        now - self[target].lastActive < Self.linger
    }

    /// +1 or -1 while the latest step is recent, otherwise 0 (knob held still).
    func direction(_ target: VolumeTarget, at now: TimeInterval) -> Int {
        now - self[target].lastStep < Self.directionHold ? self[target].direction : 0
    }

    /// The next moment a knob or arrow would disappear without any new frame, so the
    /// controller can refresh then even if the camera stops sending frames.
    func nextChange(after now: TimeInterval) -> TimeInterval? {
        [video, spotify]
            .flatMap { [$0.lastActive + Self.linger, $0.lastStep + Self.directionHold] }
            .filter { $0.isFinite && $0 > now }
            .min()
    }

    private mutating func set(_ knob: Knob, for target: VolumeTarget) {
        switch target {
        case .video: video = knob
        case .spotify: spotify = knob
        }
    }
}

/// What one floating knob displays; built from AppModel's existing state each frame.
struct FloatingKnobDisplay: Equatable {
    var target: VolumeTarget
    var radians = 0.0
    var direction = 0
    var result: VolumeOutputResult?

    var hand: String { target == .video ? "Left hand" : "Right hand" }
    var title: String { target == .video ? "YouTube" : "Spotify" }
    var volumeLabel: String { result?.label ?? "—" }
}

/// Owns the two click-through corner panels. AppModel pushes state into `update` on every
/// processed frame and calls `hideAll` whenever volume control stops. — Claude Opus 5.5
@MainActor
final class FloatingVolumeKnobs {
    private var activity = FloatingKnobActivity()
    private var dials = VolumeDialPositions()
    private var panels: [KnobCorner: FloatingKnobPanel] = [:]
    private var refreshTask: Task<Void, Never>?

    func update(status: VolumeHandStatus, step: (target: VolumeTarget, delta: Int)?, dials: VolumeDialPositions) {
        let now = ProcessInfo.processInfo.systemUptime
        activity.update(status: status, step: step, at: now)
        self.dials = dials
        refresh(at: now)
    }

    func recordOutputResult(_ result: VolumeOutputResult, for target: VolumeTarget) {
        let now = ProcessInfo.processInfo.systemUptime
        activity.recordOutputResult(result, for: target, at: now)
        refresh(at: now)
    }

    /// Hides both knobs at once and forgets the current twists, e.g. camera or volume
    /// controls turned off. The panels are kept for reuse.
    func hideAll() {
        activity = FloatingKnobActivity()
        refreshTask?.cancel()
        refreshTask = nil
        panels.values.forEach { $0.fadeOut() }
    }

    private func refresh(at now: TimeInterval) {
        for target in [VolumeTarget.video, .spotify] {
            let corner = KnobCorner(target)
            guard activity.isVisible(target, at: now) else {
                panels[corner]?.fadeOut()
                continue
            }
            let panel = panels[corner] ?? {
                let panel = FloatingKnobPanel(corner: corner)
                panels[corner] = panel
                return panel
            }()
            panel.show(FloatingKnobDisplay(target: target, radians: dials[target],
                                           direction: activity.direction(target, at: now),
                                           result: activity[target].outputResult))
        }
        // Frames normally keep arriving and refresh the knobs, but schedule the next fade too
        // so a knob never sticks on screen if frames stop (camera paused, app busy).
        refreshTask?.cancel()
        refreshTask = nil
        guard let next = activity.nextChange(after: now) else { return }
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next - now + 0.02))
            guard !Task.isCancelled else { return }
            self?.refresh(at: ProcessInfo.processInfo.systemUptime)
        }
    }
}

enum KnobCorner: Hashable {
    case topLeft, topRight

    init(_ target: VolumeTarget) {
        self = target == .video ? .topLeft : .topRight
    }

    /// Ethan's main screen is macOS's primary display (the one with the menu bar,
    /// `NSScreen.screens.first`), not `NSScreen.main`, which follows whichever window is key.
    /// `visibleFrame` keeps the knob below the menu bar and clear of the Dock.
    static func frame(for corner: KnobCorner, size: CGSize, screens: [NSScreen] = NSScreen.screens) -> CGRect? {
        guard let screen = screens.first ?? NSScreen.main else { return nil }
        let area = screen.visibleFrame
        let inset: CGFloat = 14
        let x = corner == .topLeft ? area.minX + inset : area.maxX - size.width - inset
        return CGRect(x: x, y: area.maxY - size.height - inset, width: size.width, height: size.height)
    }
}

/// A borderless, non-activating, click-through panel. It never becomes key or main, ignores
/// the mouse, stays out of the window cycle and Mission Control, and appears on every Space
/// (including full-screen apps), so it can't take focus from Voice, OBS or whatever Ethan is
/// using. — Claude Opus 5.5
private final class FloatingKnobPanel: NSPanel {
    private static let size = CGSize(width: 150, height: 168)
    private let corner: KnobCorner
    private let content = FloatingKnobContent()
    /// Whether the panel should currently be on screen; guards the fade-out completion so a
    /// knob that reappeared mid-fade isn't ordered out.
    private var isShown = false

    init(corner: KnobCorner) {
        self.corner = corner
        super.init(contentRect: CGRect(origin: .zero, size: Self.size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = NSHostingView(rootView: FloatingKnobView(content: content))
        alphaValue = 0
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(_ display: FloatingKnobDisplay) {
        if content.display != display { content.display = display }
        // Recomputed each time so a display change (main screen swapped, resolution changed)
        // moves the knob to the right corner on the next frame.
        if let frame = KnobCorner.frame(for: corner, size: Self.size), frame != self.frame {
            setFrame(frame, display: false)
        }
        guard !isShown else { return }
        isShown = true
        // orderFrontRegardless shows the panel without activating Control Hand.
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            animator().alphaValue = 1
        }
    }

    func fadeOut() {
        guard isShown else { return }
        isShown = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isShown else { return }
                self.orderOut(nil)
            }
        }
    }
}

@MainActor
@Observable
final class FloatingKnobContent {
    var display: FloatingKnobDisplay?
}

/// The knob card: hand and app, the same `RotationKnob` as the main window (scaled up), the
/// latest volume reply and an up/down arrow while it's changing.
struct FloatingKnobView: View {
    let content: FloatingKnobContent

    var body: some View {
        if let display = content.display {
            VStack(spacing: 6) {
                VStack(spacing: 1) {
                    Text(display.hand).font(.caption).foregroundStyle(.secondary)
                    Text(display.title).font(.headline)
                }
                RotationKnob(title: display.title, radians: display.radians, phase: .engaged, showsAngle: false)
                    .scaleEffect(1.35)
                    .frame(height: 76)
                    .accessibilityHidden(true)
                HStack(spacing: 4) {
                    if display.direction != 0 {
                        Image(systemName: display.direction > 0 ? "arrow.up" : "arrow.down")
                            .foregroundStyle(.green)
                    }
                    Text(display.volumeLabel)
                        .monospacedDigit()
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                .font(.title3.weight(.semibold))
                .minimumScaleFactor(0.5)
            }
            .padding(12)
            .frame(width: 150, height: 168)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .environment(\.colorScheme, .dark)
        }
    }
}
