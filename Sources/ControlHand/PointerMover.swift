import CoreGraphics
import ControlHandCore

/// Moves the system pointer and posts complete single left clicks for holding the pointer still
/// during a pinch. No button is held between frames or dragged.
///
/// Each move starts from the cursor's current position, so the physical mouse or trackpad
/// keeps working and its movement is never undone. Used only on the pipeline's frame queue. — Claude Opus 5.5; GPT-6.1 Sol
final class PointerMover {
    private let eventSource: CGEventSource? = {
        let source = CGEventSource(stateID: .hidSystemState)
        // macOS can briefly ignore real mouse input after a synthetic event; zero keeps the
        // physical mouse responsive while a pinch is moving the pointer.
        source?.localEventsSuppressionInterval = 0
        return source
    }()

    /// Reads the actual cursor, including any physical mouse movement, and where `delta` whole
    /// points in CoreGraphics global coordinates (y down) would take it on the connected
    /// displays. Posts nothing. A zero delta keeps the cursor exactly where it is. — Claude Opus 5.5
    func sample(moving delta: CGVector) -> HoldStillPointerSample? {
        guard let cursor = CGEvent(source: nil)?.location else { return nil }
        let target = delta == .zero ? cursor
            : DisplayClamp.clamp(CGPoint(x: cursor.x + delta.dx, y: cursor.y + delta.dy), toDisplays: Self.activeDisplayBounds())
        return HoldStillPointerSample(cursor: cursor, step: delta, target: target, isButtonHeld: Self.isAnyMouseButtonDown())
    }

    /// Moves the cursor from `current` to `target`, both from this frame's `sample`. The caller
    /// skips the move while a physical button is held, so a drag is never broken. Accessibility
    /// access is checked before every event, so revoking it stops movement on the next frame. — Claude Opus 5.5
    func move(from current: CGPoint, to target: CGPoint) -> PointerMoveResult {
        guard CGPreflightPostEventAccess() else { return .accessibilityOff }
        guard let event = CGEvent(mouseEventSource: eventSource, mouseType: .mouseMoved,
                                  mouseCursorPosition: target, mouseButton: .left) else { return .failed }
        // Relative deltas let apps that read raw motion see the same movement.
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64((target.x - current.x).rounded()))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64((target.y - current.y).rounded()))
        event.post(tap: .cghidEventTap)
        return .moved
    }

    /// Posts a left-button down/up pair at `location`, the position this frame just read or
    /// moved the cursor to, never an older saved position. Both events are constructed before
    /// either is posted, so allocation failure cannot leave a button held. The pair has no
    /// added delay and never interrupts a physical mouse button already held. — GPT-6.1 Sol; Claude Opus 5.5
    func click(at location: CGPoint) -> PointerMoveResult {
        guard CGPreflightPostEventAccess() else { return .accessibilityOff }
        guard !Self.isAnyMouseButtonDown() else { return .skippedButtonHeld }
        guard let down = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseDown,
                                 mouseCursorPosition: location, mouseButton: .left),
              let up = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseUp,
                               mouseCursorPosition: location, mouseButton: .left) else { return .failed }
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return .clicked
    }

    private static func isAnyMouseButtonDown() -> Bool {
        [CGMouseButton.left, .right, .center].contains { CGEventSource.buttonState(.combinedSessionState, button: $0) }
    }

    /// Bounds of every active display in CoreGraphics global coordinates. — Claude Opus 5.5
    private static func activeDisplayBounds() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return [] }
        return displays.prefix(Int(count)).map(CGDisplayBounds)
    }
}

/// The outcome of one attempted pointer action. A posted event is not proof an app acted on it. — Claude Opus 5.5; GPT-6.1 Sol
enum PointerMoveResult: Equatable {
    /// No action was due, or Stop or Move and click off won the race with this frame. — Claude Opus 5.5; GPT-6.1 Sol
    case notRequested
    case moved
    case clicked
    case skippedButtonHeld
    /// Accessibility access is off; the pipeline turns Move and click off. — Claude Opus 5.5
    case accessibilityOff
    case failed
}
