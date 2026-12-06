import CoreGraphics
import Foundation

/// Turns detected hands into relative pointer motion: pinch to grab, release to let go.
///
/// Ethan's request, verbatim: "maybe a bpinch action with my inde and thumb causes it to move
/// the mouse". The agreed mapping:
/// - Pinch thumb and index finger and hold: the pointer follows the hand's motion, starting
///   from wherever the cursor already is. It never jumps to an absolute hand position.
/// - Release: the pointer stops, so the hand can be repositioned, like lifting a mouse.
/// - Pinch again: a fresh anchor is taken from that frame, so nothing jumps.
/// - It is not a click. Nothing here presses or drags a mouse button.
///
/// Safety rules: tracking starts unarmed, and any lost, unclear or switched hand freezes
/// motion and disarms it. A visible open hand must be seen before the next pinch can engage,
/// so a hand that comes back already pinched cannot cause surprise motion. Ethan asked for no
/// dwell, debounce, timed smoothing or sleeps, so every decision uses only the current frame;
/// the only filter is spatial (see `PinchMotionConfig.jitterRadius`). — Claude Opus 5.5
public struct PinchMotionTracker: Sendable {
    public var config: PinchMotionConfig

    /// True once an open hand has been seen since the last loss or reset. — Claude Opus 5.5
    private var isArmed = false
    private var activePinch: ActivePinch?
    /// Last palm position of the followed hand, used to keep following the same hand. — Claude Opus 5.5
    private var lastPalmCenter: CGPoint?

    public init(config: PinchMotionConfig = PinchMotionConfig()) {
        self.config = config
    }

    /// Processes one camera frame. `hands` are every hand Vision reported in that frame, and
    /// `speed` multiplies `config.pointerPointsPerHandSize`. The returned delta is in whole
    /// points in CoreGraphics global coordinates (y grows downward). — Claude Opus 5.5
    public mutating func update(hands: [HandObservation], speed: Double) -> PinchMotionUpdate {
        let measurements = hands.compactMap { HandMeasurement.measure($0, config: config) }
        guard let hand = selectHand(from: measurements) else {
            let event: PinchMotionEvent? = activePinch == nil ? nil : .lost
            reset()
            return PinchMotionUpdate(phase: hands.isEmpty ? .noHand : .handUnclear, pointerDelta: .zero, event: event, hand: nil)
        }

        var event: PinchMotionEvent?
        if var pinch = activePinch {
            if pinch.isContinuous(with: hand, config: config) {
                lastPalmCenter = hand.palmCenter
                if hand.pinchRatio >= config.releasePinchRatio {
                    activePinch = nil
                    isArmed = true
                    return PinchMotionUpdate(phase: .ready, pointerDelta: .zero, event: .released, hand: hand)
                }
                // Between the engage and release thresholds the pinch holds (hysteresis), so a
                // slightly loosened grip keeps moving instead of flickering off and on.
                let delta = pinch.advance(to: hand.palmCenter, config: config, speed: speed)
                activePinch = pinch
                return PinchMotionUpdate(phase: .pinching, pointerDelta: delta, event: nil, hand: hand)
            }
            // A jump or a different hand: freeze, then treat this hand as newly seen and unarmed.
            reset()
            event = .lost
        }

        lastPalmCenter = hand.palmCenter
        if hand.pinchRatio >= config.releasePinchRatio {
            isArmed = true
        }
        if isArmed && hand.pinchRatio <= config.engagePinchRatio {
            // The engaging frame only records the anchor, so the cursor never jumps on re-pinch.
            activePinch = ActivePinch(engagedHand: hand)
            return PinchMotionUpdate(phase: .pinching, pointerDelta: .zero, event: .engaged, hand: hand)
        }
        return PinchMotionUpdate(phase: isArmed ? .ready : .waitingForRelease, pointerDelta: .zero, event: event, hand: hand)
    }

    /// Forgets the current pinch and requires a visible open hand before the next one. Called
    /// on loss, and by the app whenever the camera starts or stops or Move pointer changes. — Claude Opus 5.5
    public mutating func reset() {
        activePinch = nil
        isArmed = false
        lastPalmCenter = nil
    }

    /// Follows the hand nearest the previous palm position; with no history, the largest hand,
    /// which is usually the one closest to the camera. — Claude Opus 5.5
    private func selectHand(from measurements: [HandMeasurement]) -> HandMeasurement? {
        guard let previous = lastPalmCenter else {
            return measurements.max { $0.handSize < $1.handSize }
        }
        return measurements.min { $0.palmCenter.distance(to: previous) < $1.palmCenter.distance(to: previous) }
    }
}

/// Thresholds and scales for `PinchMotionTracker`. Distances are in palm lengths
/// (`HandMeasurement.handSize`) unless stated, so they behave the same near or far from the
/// camera. These defaults are first estimates and still need tuning with a live webcam. — Claude Opus 5.5
public struct PinchMotionConfig: Equatable, Sendable {
    /// Thumb-to-index distance at or below which an armed hand starts a pinch. — Claude Opus 5.5
    public var engagePinchRatio: Double = 0.30
    /// Thumb-to-index distance at or above which a pinch ends. Kept well above
    /// `engagePinchRatio` so one noisy frame near the boundary cannot toggle the pinch. — Claude Opus 5.5
    public var releasePinchRatio: Double = 0.45
    /// Vision joint confidence below which a hand is treated as unclear rather than trusted. — Claude Opus 5.5
    public var minimumJointConfidence: Double = 0.3
    /// Smallest accepted hand size, in frame heights. Smaller hands are too far away or a
    /// collapsed detection, and their pinch ratio is unreliable. — Claude Opus 5.5
    public var minimumHandSize: Double = 0.04
    /// Largest accepted hand size, in frame heights. — Claude Opus 5.5
    public var maximumHandSize: Double = 1.2
    /// Palm movement within this radius of the filtered position is ignored, so a still hand
    /// cannot creep the cursor. Beyond it, motion passes through one to one. Spatial only:
    /// there is no timing or averaging, so it adds no delay. — Claude Opus 5.5
    public var jitterRadius: Double = 0.025
    /// Larger palm movement in one frame is treated as Vision switching to another hand, or a
    /// glitch, and counts as a loss rather than motion. — Claude Opus 5.5
    public var maximumFrameJump: Double = 1.0
    /// Pointer points moved per palm length of hand movement at speed 1. — Claude Opus 5.5
    public var pointerPointsPerHandSize: Double = 600

    public init() {}
}

/// What the tracker decided for one frame. — Claude Opus 5.5
public struct PinchMotionUpdate: Equatable, Sendable {
    public let phase: PinchMotionPhase
    /// Whole points to move the pointer, in CoreGraphics global coordinates (y down). — Claude Opus 5.5
    public let pointerDelta: CGVector
    public let event: PinchMotionEvent?
    /// The followed hand, for the preview overlay. Nil when no usable hand was found. — Claude Opus 5.5
    public let hand: HandMeasurement?
}

/// The tracker's state after a frame, shown as the app's status. — Claude Opus 5.5
public enum PinchMotionPhase: Equatable, Sendable {
    /// No hand in this frame. — Claude Opus 5.5
    case noHand
    /// A hand was detected but rejected for low confidence or impossible geometry. — Claude Opus 5.5
    case handUnclear
    /// A hand is visible but not open since the last loss, so pinching won't engage yet. — Claude Opus 5.5
    case waitingForRelease
    /// An open hand is armed; pinching will engage. — Claude Opus 5.5
    case ready
    /// Pinch held; the pointer follows the hand. — Claude Opus 5.5
    case pinching
}

/// Transitions worth recording in the diagnostic log. — Claude Opus 5.5
public enum PinchMotionEvent: Equatable, Sendable {
    case engaged
    case released
    /// The hand disappeared, became unclear or switched during a pinch. — Claude Opus 5.5
    case lost
}

/// State of one held pinch. — Claude Opus 5.5
private struct ActivePinch: Sendable {
    /// Hand size when the pinch began. Motion is scaled by this fixed value rather than each
    /// frame's size, so detection noise in the size cannot scale the motion. — Claude Opus 5.5
    let handSizeAtEngage: Double
    let chirality: HandChirality
    /// Palm position after the jitter filter; the anchor that motion is measured from. — Claude Opus 5.5
    var filteredPalm: CGPoint
    var lastRawPalm: CGPoint
    /// Sub-point motion carried between frames so slow movement isn't rounded away. — Claude Opus 5.5
    var remainder = CGVector.zero

    init(engagedHand hand: HandMeasurement) {
        handSizeAtEngage = hand.handSize
        chirality = hand.chirality
        filteredPalm = hand.palmCenter
        lastRawPalm = hand.palmCenter
    }

    /// False when the new hand cannot be the same hand as the last frame. — Claude Opus 5.5
    func isContinuous(with hand: HandMeasurement, config: PinchMotionConfig) -> Bool {
        if chirality != .unknown, hand.chirality != .unknown, chirality != hand.chirality {
            return false
        }
        return hand.palmCenter.distance(to: lastRawPalm) <= config.maximumFrameJump * handSizeAtEngage
    }

    /// Moves the anchor toward the new palm position and returns whole pointer points. — Claude Opus 5.5
    mutating func advance(to palm: CGPoint, config: PinchMotionConfig, speed: Double) -> CGVector {
        lastRawPalm = palm
        let offset = CGVector(dx: palm.x - filteredPalm.x, dy: palm.y - filteredPalm.y)
        let distance = hypot(offset.dx, offset.dy)
        let radius = config.jitterRadius * handSizeAtEngage
        guard distance > radius else { return .zero }

        // Drag the filtered point along behind the hand at `radius`. The emitted motion always
        // stays within `radius` of the real hand, so noise cannot accumulate into drift.
        let keptFraction = (distance - radius) / distance
        let handMotion = CGVector(dx: offset.dx * keptFraction, dy: offset.dy * keptFraction)
        filteredPalm.x += handMotion.dx
        filteredPalm.y += handMotion.dy

        let safeSpeed = speed.isFinite ? max(0, speed) : 0
        let pointsPerUnit = config.pointerPointsPerHandSize * safeSpeed / handSizeAtEngage
        // View space y grows upward but CoreGraphics global y grows downward, so y flips here.
        let exact = CGVector(dx: handMotion.dx * pointsPerUnit + remainder.dx,
                             dy: -handMotion.dy * pointsPerUnit + remainder.dy)
        let whole = CGVector(dx: exact.dx.rounded(.towardZero), dy: exact.dy.rounded(.towardZero))
        remainder = CGVector(dx: exact.dx - whole.dx, dy: exact.dy - whole.dy)
        return whole
    }
}
