import CoreGraphics
import Foundation

public enum VolumeTarget: Equatable, Sendable {
    case video, spotify

    public init?(hand: HandChirality) {
        switch hand {
        case .left: self = .video
        case .right: self = .spotify
        case .unknown: return nil
        }
    }

    public static func level(_ level: Int, adjustedBy delta: Int) -> Int {
        min(100, max(0, level + delta))
    }
}

public enum VolumeHandStatus: Equatable, Sendable {
    case none
    case partial(VolumeTarget?)
    case closed(VolumeTarget)
    case turnedAway(VolumeTarget)
    case unassigned
    case ambiguous
    case detected(VolumeTarget)
    case checking(VolumeTarget)
    case engaged(VolumeTarget)

    public var target: VolumeTarget? {
        switch self {
        case .none, .ambiguous, .unassigned: return nil
        case .partial(let target): return target
        case .closed(let target), .turnedAway(let target), .detected(let target),
             .checking(let target), .engaged(let target): return target
        }
    }
}

public struct PalmArm: Sendable {
    public let target: VolumeTarget
    public let wrist: HandJoint
    public init(target: VolumeTarget, wrist: HandJoint) {
        self.target = target
        self.wrist = wrist
    }
}

public struct PalmObservation: Sendable {
    public let wrist: HandJoint
    public let fingerBases: [HandJoint]
    /// Thumb through little finger, each from base to tip in Vision joint order.
    public let fingers: [[HandJoint]]
    public let arms: [PalmArm]

    public init(wrist: HandJoint, fingers: [[HandJoint]], arms: [PalmArm]) {
        self.wrist = wrist
        self.fingers = fingers
        fingerBases = fingers.dropFirst().compactMap(\.first)
        self.arms = arms
    }
}

public struct KnobHand: Equatable, Sendable {
    public let target: VolumeTarget
    public let wrist: CGPoint
    public let angle: Double

    public static func detect(_ palms: [PalmObservation]) -> (status: VolumeHandStatus, hand: Self?) {
        var accepted: [Self] = []
        var observed: [VolumeHandStatus] = []
        for palm in palms {
            guard let geometry = geometry(of: palm) else {
                let arm = matchedArm(for: palm, length: 0.06)
                observed.append(.partial(arm?.target))
                continue
            }
            guard let arm = matchedArm(for: palm, length: geometry.length) else {
                observed.append(.unassigned)
                continue
            }
            switch pose(of: palm, geometry: geometry, target: arm.target) {
            case .unclear:
                observed.append(.partial(arm.target))
            case .closed:
                observed.append(.closed(arm.target))
            case .turnedAway:
                observed.append(.turnedAway(arm.target))
            case .open:
                accepted.append(Self(target: arm.target, wrist: palm.wrist.location, angle: geometry.angle))
            }
        }
        if accepted.count > 1 { return (.ambiguous, nil) }
        if let hand = accepted.first { return (.detected(hand.target), hand) }
        return (observed.first ?? .none, nil)
    }

    private enum Pose { case open, closed, turnedAway, unclear }
    private enum FingerShape { case extended, curled, unclear }

    private static func pose(of palm: PalmObservation, geometry: PalmGeometry, target: VolumeTarget) -> Pose {
        // Ethan's knob pose is an open, flat palm facing the camera. In user-view coordinates,
        // the left palm's little-finger side is clockwise from its thumb side only when its back
        // faces the camera. Use the signed knuckle order after binding the anatomical wrist.
        // This test rotates with the hand and has no shoulder or screen-height cutoff. — GPT-6.2 Sol
        let facingSign = target == .video ? -1.0 : 1.0
        guard geometry.alignment * facingSign >= 0.65, geometry.width / geometry.length >= 0.34 else {
            return .turnedAway
        }
        guard palm.fingers.count == 5, palm.fingers.allSatisfy({ $0.count == 4 }) else { return .unclear }
        let thumb = reliableFinger(palm.fingers[0])
        let indexTip = palm.fingers[1][3]
        let littleTip = palm.fingers[4][3]
        guard let thumb, trusted(indexTip, at: 0.40), trusted(littleTip, at: 0.40) else {
            return .unclear
        }
        let shapes = palm.fingers.dropFirst().map { finger -> FingerShape in
            guard let joints = reliableFinger(finger) else { return .unclear }
            let vector = finger[3].location - finger[0].location
            let span = hypot(vector.dx, vector.dy)
            return vector.dot(geometry.up) >= geometry.length * 0.30
                && span >= geometry.length * 0.46 && isStraight(joints, span: span) ? .extended : .curled
        }
        let thumbSpan = palm.fingers[0][3].location.distance(to: palm.fingers[0][0].location)
        let across = geometry.across
        let thumbSpread = (palm.fingerBases[0].location - palm.fingers[0][3].location).dot(across)
        let fingerSpread = (littleTip.location - indexTip.location).dot(across)
        guard !shapes.contains(.curled), thumbSpread >= geometry.width * 0.10,
              thumbSpan >= geometry.length * 0.36, isStraight(thumb, span: thumbSpan),
              fingerSpread >= geometry.width * 1.08 else {
            return .closed
        }
        guard shapes.filter({ $0 == .extended }).count >= 3 else { return .unclear }
        return .open
    }

    private static func reliableFinger(_ joints: [HandJoint]) -> [HandJoint]? {
        guard trusted(joints[0], at: 0.40), trusted(joints[3], at: 0.40) else { return nil }
        // The high-mounted camera can hide a middle joint even with the palm and
        // fingertips clear. Use the visible chain, but require an interior point
        // so a bent finger cannot qualify using only its base and tip. — GPT-6.2 Sol
        let reliable = joints.filter { trusted($0, at: 0.40) }
        return reliable.count >= 3 ? reliable : nil
    }

    private static func isStraight(_ finger: [HandJoint], span: Double) -> Bool {
        let path = zip(finger, finger.dropFirst()).reduce(0.0) {
            $0 + $1.0.location.distance(to: $1.1.location)
        }
        return span >= path * 0.85
    }

    private struct PalmGeometry {
        let length: Double
        let width: Double
        let up: CGVector
        let across: CGVector
        let alignment: Double
        let angle: Double
    }

    init(target: VolumeTarget, wrist: CGPoint = .zero, angle: Double) {
        self.target = target
        self.wrist = wrist
        self.angle = angle
    }

    private static func geometry(of palm: PalmObservation) -> PalmGeometry? {
        let joints = [palm.wrist] + palm.fingerBases
        guard palm.fingerBases.count == 4, joints.allSatisfy({ trusted($0, at: 0.55) }) else { return nil }
        let bases = palm.fingerBases.map(\.location)
        let center = CGPoint(x: bases.map(\.x).reduce(0, +) / 4, y: bases.map(\.y).reduce(0, +) / 4)
        let wristToBases = center - palm.wrist.location
        let knuckleSpan = bases[3] - bases[0]
        let size = hypot(wristToBases.dx, wristToBases.dy)
        let width = hypot(knuckleSpan.dx, knuckleSpan.dy)
        guard (0.027...0.32).contains(size), (0.12...1.55).contains(width / size) else { return nil }
        let up = CGVector(dx: wristToBases.dx / size, dy: wristToBases.dy / size)
        let across = CGVector(dx: knuckleSpan.dx / width, dy: knuckleSpan.dy / width)

        // Combine wrist-to-knuckles and the perpendicular across the four finger bases.
        let perpendicular = CGVector(dx: -across.dy, dy: across.dx)
        let alignment = perpendicular.dot(up)
        let ordered = zip(bases, bases.dropFirst()).allSatisfy { first, next in
            (next - first).dot(across) / width > 0.07
        }
        guard ordered else { return nil }
        let weight = alignment.sign == .minus ? -0.55 : 0.55
        let rotation = atan2(up.dx + weight * perpendicular.dx, up.dy + weight * perpendicular.dy)
        return PalmGeometry(length: size, width: width, up: up, across: across, alignment: alignment, angle: rotation)
    }

    // Apple Vision's cropped hand label may swap sides between palm and back
    // views. Bind the hand to a unique anatomical wrist before targeting audio. — GPT-6.2 Sol
    private static func matchedArm(for palm: PalmObservation, length: Double) -> PalmArm? {
        guard trusted(palm.wrist, at: 0.55) else { return nil }
        // The body model's wrist drifts toward the elbow when a palm is held
        // close to the downward-facing camera. Scale the allowed mismatch
        // with palm size, and require low-confidence matches to be close.
        let tolerance = min(0.12, max(0.038, length * 0.96))
        let matches = palm.arms.compactMap { arm -> (PalmArm, Double)? in
            guard trusted(arm.wrist, at: 0.18) else { return nil }
            let distance = Double(palm.wrist.location.distance(to: arm.wrist.location))
            return (arm, distance)
        }.sorted { $0.1 < $1.1 }
        guard let nearest = matches.first else { return nil }
        guard nearest.1 <= tolerance else { return nil }
        if matches.count > 1, matches[1].1 - nearest.1 < max(0.018, length * 0.20) { return nil }
        if nearest.0.wrist.confidence < 0.40 {
            let otherWristIsClearlySeparate = matches.count > 1
                && matches[1].0.wrist.confidence >= 0.55 && matches[1].1 >= length * 1.7
            let hasCloseWrist = nearest.0.wrist.confidence >= 0.26 && nearest.1 <= length * 0.65
            guard otherWristIsClearlySeparate || hasCloseWrist else { return nil }
        }
        return nearest.0
    }

    private static func trusted(_ joint: HandJoint, at confidence: Double) -> Bool {
        joint.confidence >= confidence && joint.location.x.isFinite && joint.location.y.isFinite
    }
}

public struct VolumeGesture {
    private static let poseGracePeriod = 0.18
    public struct Update: Equatable, Sendable {
        public let target: VolumeTarget?
        public let checkingTarget: VolumeTarget?
        public let engagement: Int
        public let delta: Int
        public let rotation: Double
    }

    private var previous: KnobHand?
    private var lastFrame: Double?
    private var neutralSince: Double?
    private var referenceAngle = 0.0
    private var smoothedAngle = 0.0
    private var rotation = 0.0
    private var displayedRotation = 0.0
    private var hasMissingPose = false
    private var lastStep = -Double.infinity
    private var hasEngaged = false
    private var engagement = 0

    public init() {}

    public mutating func reset() {
        previous = nil
        lastFrame = nil
        neutralSince = nil
        hasEngaged = false
        hasMissingPose = false
        rotation = 0
        displayedRotation = 0
    }

    public mutating func update(hand: KnobHand?, status: VolumeHandStatus = .none, time: Double, age: Double) -> Update {
        guard time.isFinite, age.isFinite, (-0.02...0.16).contains(age),
              lastFrame.map({ time > $0 }) ?? true else {
            reset()
            return result()
        }
        guard let hand else {
            // A briefly unclear frame suspends output immediately. Keep the dial in place
            // while checking the same hand; closing or turning it away ends the gesture.
            switch status {
            case .none, .partial, .unassigned:
                if hasEngaged, let previous, let lastFrame, time - lastFrame <= Self.poseGracePeriod {
                    hasMissingPose = true
                    return result(checking: previous.target)
                }
            default: break
            }
            reset()
            return result()
        }
        let step = previous.map { Self.wrapped(hand.angle - $0.angle) }
        let elapsed = lastFrame.map { time - $0 } ?? .infinity
        let continuous = previous?.target == hand.target && elapsed <= (hasMissingPose ? Self.poseGracePeriod : 0.19)
            && (previous.map { $0.wrist.distance(to: hand.wrist) < 0.075 } ?? false)
            && (step.map { abs($0) < Self.radians(hasMissingPose ? 14 : 32) } ?? false)
        lastFrame = time
        previous = hand

        if !continuous {
            hasEngaged = false
            hasMissingPose = false
            neutralSince = time
            referenceAngle = hand.angle
            smoothedAngle = 0
            rotation = 0
            displayedRotation = 0
            return result()
        }
        if !hasEngaged {
            guard let neutralSince, time - neutralSince >= 0.18 else {
                return result()
            }
            // Confirm a continuous open-palm pose even if Ethan's twist has
            // already started. Anchor here so entering the pose never adds
            // a volume step or turns the dial retroactively. — GPT-6.2 Sol
            hasEngaged = true
            engagement += 1
            referenceAngle = hand.angle
            lastStep = time
            return result(target: hand.target)
        }
        if hasMissingPose {
            hasMissingPose = false
            // Invalidate pending intents from before the gap and discard movement while
            // the pose was unclear. Preserve only the dial's last visible rotation.
            engagement += 1
            referenceAngle = hand.angle
            smoothedAngle = 0
            rotation = displayedRotation
            lastStep = time
            return result(target: hand.target)
        }

        rotation += step ?? 0
        displayedRotation += (rotation - displayedRotation) * (1 - exp(-elapsed / 0.055))
        let offset = Self.wrapped(hand.angle - referenceAngle)
        smoothedAngle += Self.wrapped(offset - smoothedAngle) * 0.45
        let detent = Self.radians(11)
        guard abs(smoothedAngle) >= detent, abs(offset) >= detent,
              smoothedAngle.sign == offset.sign, time - lastStep >= 0.11 else {
            return result(target: hand.target)
        }
        let direction = smoothedAngle > 0 ? 1.0 : -1.0
        // Consume one detent, relative to the latest physical position. No residual queue can
        // drain after motion stops, after a volume limit, or on the next engagement. — GPT-6.2 Sol
        referenceAngle = Self.wrapped(hand.angle - direction * Self.radians(2))
        smoothedAngle = 0
        lastStep = time
        return result(target: hand.target, delta: Int(direction) * 5)
    }

    private func result(target: VolumeTarget? = nil, checking: VolumeTarget? = nil, delta: Int = 0) -> Update {
        Update(target: target, checkingTarget: checking, engagement: engagement, delta: delta, rotation: displayedRotation)
    }

    static func wrapped(_ radians: Double) -> Double {
        atan2(sin(radians), cos(radians))
    }

    private static func radians(_ degrees: Double) -> Double {
        degrees * .pi / 180
    }
}

private extension CGPoint {
    static func - (lhs: CGPoint, rhs: CGPoint) -> CGVector {
        CGVector(dx: lhs.x - rhs.x, dy: lhs.y - rhs.y)
    }
}

private extension CGVector {
    func dot(_ other: CGVector) -> Double { dx * other.dx + dy * other.dy }
}
