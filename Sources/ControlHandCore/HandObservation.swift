import CoreGraphics
import Foundation

/// The joints Control Hand reads from one detected hand, already in view space
/// (see `HandJoint`). The app fills this from Apple Vision's hand-pose observation. — Claude Opus 5.5
public struct HandObservation: Equatable, Sendable {
    public var thumbTip: HandJoint
    public var indexTip: HandJoint
    public var wrist: HandJoint
    /// Vision's index MCP joint, the knuckle at the base of the index finger. — Claude Opus 5.5
    public var indexKnuckle: HandJoint
    /// Vision's middle MCP joint. — Claude Opus 5.5
    public var middleKnuckle: HandJoint
    /// Vision's little-finger MCP joint. — Claude Opus 5.5
    public var littleKnuckle: HandJoint
    public var chirality: HandChirality

    public init(thumbTip: HandJoint, indexTip: HandJoint, wrist: HandJoint, indexKnuckle: HandJoint,
                middleKnuckle: HandJoint, littleKnuckle: HandJoint, chirality: HandChirality) {
        self.thumbTip = thumbTip
        self.indexTip = indexTip
        self.wrist = wrist
        self.indexKnuckle = indexKnuckle
        self.middleKnuckle = middleKnuckle
        self.littleKnuckle = littleKnuckle
        self.chirality = chirality
    }
}

/// A hand that passed the confidence and geometry checks, reduced to what the tracker needs. — Claude Opus 5.5
public struct HandMeasurement: Equatable, Sendable {
    /// Mean of the wrist and three knuckles. Opening or closing the pinch barely moves these
    /// joints, so engaging and releasing don't nudge the pointer the way fingertips would. — Claude Opus 5.5
    public let palmCenter: CGPoint
    /// Approximate palm length in frame heights. — Claude Opus 5.5
    public let handSize: Double
    /// Thumb-tip to index-tip distance divided by `handSize`, so a pinch reads the same near or
    /// far from the camera. — Claude Opus 5.5
    public let pinchRatio: Double
    public let chirality: HandChirality
    /// Fingertip positions for the preview overlay only. — Claude Opus 5.5
    public let thumbTip: CGPoint
    public let indexTip: CGPoint

    /// Returns nil for a hand that shouldn't be trusted: any needed joint below the confidence
    /// floor or non-finite, or a hand size outside the accepted range. The tracker treats nil
    /// like a missing hand, so it freezes motion. — Claude Opus 5.5
    public static func measure(_ hand: HandObservation, config: PinchMotionConfig) -> HandMeasurement? {
        let joints = [hand.thumbTip, hand.indexTip, hand.wrist, hand.indexKnuckle, hand.middleKnuckle, hand.littleKnuckle]
        let isTrusted = joints.allSatisfy {
            $0.confidence >= config.minimumJointConfidence && $0.location.x.isFinite && $0.location.y.isFinite
        }
        guard isTrusted else { return nil }

        // Use whichever of palm length or knuckle width is less foreshortened. A palm pointed at
        // the camera shortens wrist-to-knuckle; a hand seen edge-on narrows the knuckle span.
        let palmLength = hand.wrist.location.distance(to: hand.middleKnuckle.location)
        let knuckleSpan = hand.indexKnuckle.location.distance(to: hand.littleKnuckle.location)
        let handSize = max(palmLength, knuckleSpan * knuckleSpanToPalmLength)
        guard handSize.isFinite, handSize >= config.minimumHandSize, handSize <= config.maximumHandSize else { return nil }

        let palmJoints = [hand.wrist, hand.indexKnuckle, hand.middleKnuckle, hand.littleKnuckle]
        let palmCenter = CGPoint(x: palmJoints.map(\.location.x).reduce(0, +) / CGFloat(palmJoints.count),
                                 y: palmJoints.map(\.location.y).reduce(0, +) / CGFloat(palmJoints.count))
        return HandMeasurement(palmCenter: palmCenter,
                               handSize: handSize,
                               pinchRatio: hand.thumbTip.location.distance(to: hand.indexTip.location) / handSize,
                               chirality: hand.chirality,
                               thumbTip: hand.thumbTip.location,
                               indexTip: hand.indexTip.location)
    }
}

/// One hand joint in Control Hand's view space: x grows to the user's right as seen in the
/// mirrored preview, y grows upward, and both are measured in frame heights so a distance
/// means the same horizontally and vertically. — Claude Opus 5.5
public struct HandJoint: Equatable, Sendable {
    public var location: CGPoint
    /// Vision's confidence for this joint, 0 to 1. Missing joints use 0. — Claude Opus 5.5
    public var confidence: Double

    public init(location: CGPoint, confidence: Double) {
        self.location = location
        self.confidence = confidence
    }

    /// Converts a raw Vision point (0 to 1 on both axes, origin bottom-left, from the unmirrored
    /// camera image) into view space. This is the only place the image is mirrored and its
    /// aspect corrected. Mirroring here makes a hand moving to the user's right move the pointer
    /// right, matching the mirrored preview. — Claude Opus 5.5
    public static func fromVision(normalizedX: Double, normalizedY: Double, confidence: Double,
                                  frameAspectRatio: Double) -> HandJoint {
        HandJoint(location: CGPoint(x: (1 - normalizedX) * frameAspectRatio, y: normalizedY), confidence: confidence)
    }
}

/// Which hand Vision thinks it saw. Used only to notice a switch between hands. — Claude Opus 5.5
public enum HandChirality: Equatable, Sendable {
    case left
    case right
    case unknown
}

/// Index-to-little knuckle span is roughly three quarters of palm length on an adult hand, so
/// this converts the span into an equivalent palm length. An approximation, not a measurement. — Claude Opus 5.5
private let knuckleSpanToPalmLength: CGFloat = 1.33

extension CGPoint {
    /// Straight-line distance to another point. — Claude Opus 5.5
    func distance(to other: CGPoint) -> CGFloat {
        hypot(x - other.x, y - other.y)
    }
}
