import CoreGraphics
import Foundation

/// Decides when to click while a thumb/index pinch is held: move to aim, then hold the pointer
/// still.
///
/// Ethan's request, verbatim: "just when we hold the pointer still, similar inspired by magic
/// wand contrlos, it should click". It replaces the middle-finger tap, which he found hard to
/// do. His confirmed pinch movement is deliberately unchanged: `PinchMotionTracker` still moves
/// the pointer on every frame with no added wait, and this type only decides when to click.
///
/// Modelled on Magic Wand's stop-to-click (`WandDwellClick`), without its motion-sensor
/// shortcuts:
/// - Moving at least `armingTravel` after the pinch starts arms its first click. A still pinch
///   never clicks, so neither turning control on nor engaging a pinch clicks by itself.
/// - Once armed, staying within `stillnessRadius` for `pause` (Wand's 0.2 s) posts one click.
/// - Staying still repeats it every `repeatInterval` (Wand's one-second spacing). Each repeat
///   is timed from the actual previous click, so a late frame clicks once, never a burst.
/// - Leaving the stillness circle stops the repeats. After a click in the same pinch, that
///   movement alone arms the next target.
/// - Releasing or losing the pinch, a held mouse button, outside movement such as the physical
///   mouse, and any missing, late or out-of-order frame cancel everything. The hand
///   must then travel again before the next click.
///
/// There is no timer: every decision is made on a fresh camera frame, so absent frames can
/// never cause a click. Fresh frames may legitimately report identical hand positions; only
/// timestamps and delivery age establish freshness. Found and fixed by GPT-6.1 Sol. — Claude Opus 5.5; GPT-6.1 Sol
public struct HoldStillClickTracker: Sendable {
    public var config: HoldStillClickConfig

    private var lastCapturedAt: Double?
    private var lastProcessedAt: Double?
    private var session: Session?

    public init(config: HoldStillClickConfig = HoldStillClickConfig()) {
        self.config = config
    }

    /// Processes one camera frame. Call it for every frame, pinching or not, so frame gaps are
    /// measured. A returned `click` is due now, at `pointer.target`. — Claude Opus 5.5
    public mutating func update(_ frame: HoldStillClickFrame) -> HoldStillClickUpdate {
        let timingProblem = checkTiming(of: frame)
        guard let pointer = frame.pointer else {
            session = nil
            return .off
        }
        if let timingProblem {
            return cancel(timingProblem)
        }
        if pointer.isButtonHeld {
            return cancel(.buttonHeld)
        }
        guard pointer.isFinite else {
            return cancel(.unreadablePointer)
        }

        let now = frame.capturedAt
        guard var current = session else {
            session = Session(baseline: pointer, now: now)
            return HoldStillClickUpdate(click: nil, reset: nil, state: .needsMovement)
        }
        // The cursor should be where the previous frame left it. Anything else is outside
        // movement, usually Ethan's physical mouse: never click under it, and start over from
        // where the cursor actually is.
        if pointer.cursor.distance(to: current.expectedCursor) > config.outsideMovementTolerance {
            session = Session(baseline: pointer, now: now)
            return HoldStillClickUpdate(click: nil, reset: .outsideMovement, state: .needsMovement)
        }

        let scale = frame.speed.isFinite ? max(frame.speed, config.minimumDistanceScale) : 1
        current.expectedCursor = pointer.target
        current.handPosition.x += pointer.step.dx
        current.handPosition.y += pointer.step.dy

        var click: HoldStillClick?
        if current.handPosition.distance(to: current.restAnchor) > config.stillnessRadius * scale {
            current.restAnchor = current.handPosition
            current.restStart = now
            current.repeatDue = nil
            if current.hasClicked || current.handPosition.distance(to: current.origin) >= config.armingTravel * scale {
                current.isArmed = true
            }
        } else if current.isArmed, now >= current.restStart + config.pause {
            click = .first
            current.isArmed = false
            current.hasClicked = true
            // Measure the next movement from the click itself, not from where the rest began.
            current.restAnchor = current.handPosition
            current.repeatDue = now + config.repeatInterval
        } else if let repeatDue = current.repeatDue, now >= repeatDue {
            click = .repeated
            // From this click, not from when it was due: a late frame must not catch up.
            current.repeatDue = now + config.repeatInterval
        }
        session = current
        return HoldStillClickUpdate(click: click, reset: nil, state: current.state)
    }

    /// Forgets everything, including frame history. The app calls this whenever the camera starts
    /// or stops, Move and click changes, or a pointer event could not be posted. — Claude Opus 5.5
    public mutating func reset() {
        session = nil
        lastCapturedAt = nil
        lastProcessedAt = nil
    }

    private mutating func cancel(_ reason: HoldStillClickReset) -> HoldStillClickUpdate {
        session = nil
        return HoldStillClickUpdate(click: nil, reset: reason, state: .needsMovement)
    }

    /// Checks this frame's times against the previous frame's and records them. Gaps are measured
    /// on each clock separately: camera time against camera time, host time against host time.
    /// Only the age compares the two, after the capture time has been converted. — Claude Opus 5.5
    private mutating func checkTiming(of frame: HoldStillClickFrame) -> HoldStillClickReset? {
        guard frame.capturedAt.isFinite, frame.processedAt.isFinite, frame.age.isFinite else {
            lastCapturedAt = nil
            lastProcessedAt = nil
            return .unreadableTime
        }
        let previousCapturedAt = lastCapturedAt
        let previousProcessedAt = lastProcessedAt
        // Later frames are compared with this one even if it is refused, so a camera clock that
        // jumps back recovers after one frame.
        lastCapturedAt = frame.capturedAt
        lastProcessedAt = frame.processedAt
        if let previousCapturedAt, let previousProcessedAt {
            // An equal camera time means the same frame was delivered twice.
            if frame.capturedAt <= previousCapturedAt || frame.processedAt < previousProcessedAt {
                return .outOfOrderTime
            }
            if frame.capturedAt - previousCapturedAt > config.maximumFrameGap
                || frame.processedAt - previousProcessedAt > config.maximumFrameGap {
                return .frameGap
            }
        }
        // A frame can't be processed before it was captured; a negative age means the clocks
        // disagree, so its timing can't be trusted.
        if frame.age < 0 {
            return .unreadableTime
        }
        if frame.age > config.maximumFrameAge {
            return .lateFrame
        }
        return nil
    }

    /// One held pinch's click progress. Positions are pointer points in CoreGraphics global
    /// coordinates. — Claude Opus 5.5
    private struct Session {
        /// Where the pinch's own movement would have put the pointer, ignoring display edges, so a
        /// hand still pushing into an edge counts as moving even though the cursor is pinned. — Claude Opus 5.5
        var handPosition: CGPoint
        /// Where the pinch started, for the first click's arming travel. — Claude Opus 5.5
        var origin: CGPoint
        /// Centre of the current stillness circle, and the camera time the hand settled in it. — Claude Opus 5.5
        var restAnchor: CGPoint
        var restStart: Double
        /// Where this tracker's own movement left the actual cursor. — Claude Opus 5.5
        var expectedCursor: CGPoint
        var isArmed = false
        var hasClicked = false
        var repeatDue: Double?

        /// This frame only records where things are; its movement doesn't count toward a click. — Claude Opus 5.5
        init(baseline pointer: HoldStillPointerSample, now: Double) {
            handPosition = pointer.target
            origin = pointer.target
            restAnchor = pointer.target
            restStart = now
            expectedCursor = pointer.target
        }

        var state: HoldStillClickState {
            if repeatDue != nil {
                return .repeating
            }
            return isArmed ? .armed : .needsMovement
        }
    }
}

/// Hold-still click tuning. Times are seconds on the camera's clock. Distances are pointer points
/// in CoreGraphics global coordinates at Speed 1×, and scale with Speed, because Speed
/// multiplies the hand's leftover tremor into pointer points too. Every value is a first guess
/// still to be checked by hand on the real webcam. — Claude Opus 5.5
public struct HoldStillClickConfig: Equatable, Sendable {
    /// How long the pointer must stay still before the first click: Wand's 0.2 s pause. — Claude Opus 5.5
    public var pause: Double = 0.2
    /// Spacing of repeat clicks while the pointer stays still: Wand's one-second spacing. — Claude Opus 5.5
    public var repeatInterval: Double = 1.0
    /// What counts as still. Pinch movement already ignores palm tremor within 0.025 palm lengths
    /// (15 points at 1×), so a resting hand leaves only a few points of drift. 8 points, about
    /// 0.013 palm lengths or 1.3 mm for a 10 cm palm beyond that, absorbs the drift. Aiming
    /// faster than 8 points per 0.2 s (40 points a second at 1×) keeps postponing the click. — Claude Opus 5.5
    public var stillnessRadius: Double = 8
    /// Movement since the pinch started that arms its first click. Three stillness radii, so drift
    /// within the stillness circle can't add up to it. About 0.04 palm lengths beyond the tremor
    /// filter, roughly 6.5 mm of hand movement in total for a 10 cm palm. — Claude Opus 5.5
    public var armingTravel: Double = 24
    /// Smallest Speed used for scaling, so the distances stay several whole points at the
    /// slowest Speed, where the pointer moves in whole-point steps. — Claude Opus 5.5
    public var minimumDistanceScale: Double = 0.5
    /// How far the actual cursor may be from where this tracker left it before that counts as
    /// outside movement. Covers macOS pinning the cursor a point inside a display edge. — Claude Opus 5.5
    public var outsideMovementTolerance: Double = 2
    /// Longest allowed time between consecutive frames, on each clock. A 15 fps camera, common in
    /// low light, can drop one frame without a reset. — Claude Opus 5.5
    public var maximumFrameGap: Double = 0.15
    /// Oldest a frame may be when it is acted on. — Claude Opus 5.5
    public var maximumFrameAge: Double = 0.25

    public init() {}
}

/// What one camera frame tells the click tracker. — Claude Opus 5.5
public struct HoldStillClickFrame: Equatable, Sendable {
    /// The camera's presentation time for the frame, in seconds on its capture clock. Click
    /// timing uses this, so a click follows the hand rather than processing delays. — Claude Opus 5.5
    public var capturedAt: Double
    /// Host time in seconds when the frame is acted on. — Claude Opus 5.5
    public var processedAt: Double
    /// Seconds from capture to `processedAt`, with the capture time converted to the host clock. — Claude Opus 5.5
    public var age: Double
    public var speed: Double
    /// Nil unless the hand is pinching with Move and click on. — Claude Opus 5.5
    public var pointer: HoldStillPointerSample?

    public init(capturedAt: Double, processedAt: Double, age: Double, speed: Double,
                pointer: HoldStillPointerSample?) {
        self.capturedAt = capturedAt
        self.processedAt = processedAt
        self.age = age
        self.speed = speed
        self.pointer = pointer
    }
}

/// The real pointer during one pinching frame, in CoreGraphics global points. — Claude Opus 5.5
public struct HoldStillPointerSample: Equatable, Sendable {
    /// The actual cursor position, read just before this frame's movement. It includes any
    /// physical mouse movement. — Claude Opus 5.5
    public var cursor: CGPoint
    /// This frame's pinch movement before display clamping. — Claude Opus 5.5
    public var step: CGVector
    /// Where this frame leaves the cursor: `cursor` plus `step`, kept on the displays. — Claude Opus 5.5
    public var target: CGPoint
    /// A physical mouse button is down. — Claude Opus 5.5
    public var isButtonHeld: Bool

    public init(cursor: CGPoint, step: CGVector, target: CGPoint, isButtonHeld: Bool) {
        self.cursor = cursor
        self.step = step
        self.target = target
        self.isButtonHeld = isButtonHeld
    }

    var isFinite: Bool {
        [cursor.x, cursor.y, step.dx, step.dy, target.x, target.y].allSatisfy(\.isFinite)
    }
}

/// The click tracker's decision for one frame. — Claude Opus 5.5
public struct HoldStillClickUpdate: Equatable, Sendable {
    public var click: HoldStillClick?
    /// Why this frame cleared click progress, if it did. Ending the pinch isn't reported here,
    /// because the pinch's own events already cover it. — Claude Opus 5.5
    public var reset: HoldStillClickReset?
    public var state: HoldStillClickState

    public init(click: HoldStillClick?, reset: HoldStillClickReset?, state: HoldStillClickState) {
        self.click = click
        self.reset = reset
        self.state = state
    }

    public static let off = HoldStillClickUpdate(click: nil, reset: nil, state: .off)
}

public enum HoldStillClick: Equatable, Sendable {
    /// The first click after moving to a target. — Claude Opus 5.5
    case first
    /// A one-second repeat while the pointer stays still. — Claude Opus 5.5
    case repeated
}

/// Why click progress was cleared. — Claude Opus 5.5
public enum HoldStillClickReset: Equatable, Sendable {
    case buttonHeld
    /// The cursor moved by something other than the pinch, usually the physical mouse. — Claude Opus 5.5
    case outsideMovement
    /// Too long since the previous frame on either clock. — Claude Opus 5.5
    case frameGap
    /// The frame was captured too long before it was processed. — Claude Opus 5.5
    case lateFrame
    /// A frame arrived with an earlier or repeated time. — Claude Opus 5.5
    case outOfOrderTime
    /// A frame time was missing or non-finite, or the clocks disagreed. — Claude Opus 5.5
    case unreadableTime
    case unreadablePointer
}

/// Click progress, for the status line. — Claude Opus 5.5
public enum HoldStillClickState: Equatable, Sendable {
    /// Not pinching, or Move and click is off. — Claude Opus 5.5
    case off
    /// Pinching, but nothing will click until the hand moves. — Claude Opus 5.5
    case needsMovement
    /// Moved enough: holding still now clicks. — Claude Opus 5.5
    case armed
    /// Clicked and still: clicks again each second until the hand moves or releases. — Claude Opus 5.5
    case repeating
}
