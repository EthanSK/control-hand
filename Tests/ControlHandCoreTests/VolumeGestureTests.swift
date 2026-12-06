import CoreGraphics
import XCTest
@testable import ControlHandCore

final class VolumeGestureTests: XCTestCase {
    func testAnatomicalHandChoosesTargetAndUserRightIsPositive() throws {
        let left = try XCTUnwrap(measure(.left, angle: 24, x: 0.7))
        let right = try XCTUnwrap(measure(.right, angle: -24, x: 0.2))
        XCTAssertEqual(left.target, .video)
        XCTAssertEqual(right.target, .spotify)
        XCTAssertEqual(left.angle, radians(24), accuracy: 0.0001)
        XCTAssertEqual(right.angle, radians(-24), accuracy: 0.0001)
        XCTAssertNil(measure(.unknown, angle: 0))
    }

    func testPreviewFlipLeavesGestureDirectionUnchanged() throws {
        for mirrored in [true, false] {
            let visibleX = mirrored ? 0.62 : 0.38
            let rawX = mirrored ? 1 - visibleX : visibleX
            let userX = HandJoint.fromVision(normalizedX: rawX, normalizedY: 0.7,
                                             confidence: 1, frameAspectRatio: 1).location.x
            let result = try XCTUnwrap(measure(.left, angle: 24, x: userX))
            XCTAssertEqual(result.angle, radians(24), accuracy: 0.0001)
        }
    }

    func testArmingRequiresHighConfidenceOpenPalmAssociatedWithItsArm() {
        XCTAssertNil(measure(.left, angle: 0, confidence: 0.50))
        XCTAssertNil(measure(.right, angle: 0, bodyWristOffset: 0.1))
        XCTAssertNil(measure(.right, angle: 0, hasSecondHand: true))
        XCTAssertNotNil(measure(.right, angle: 0))
    }

    func testForeshortenedPalmAllowsAFaintWristOnlyWithASeparateOppositeWrist() {
        let hand = palm(.right, angle: -37, x: 0.53, wristY: 0.30)
        let weak = HandJoint(location: CGPoint(x: 0.60, y: 0.31), confidence: 0.22)
        let far = HandJoint(location: CGPoint(x: 0.15, y: 0.30), confidence: 0.76)
        let near = HandJoint(location: CGPoint(x: 0.585, y: 0.30), confidence: 0.76)
        let right = PalmArm(target: .spotify, wrist: weak)

        func detect(_ arms: [PalmArm]) -> VolumeHandStatus {
            KnobHand.detect([PalmObservation(wrist: hand.wrist, fingers: hand.fingers, arms: arms)]).status
        }
        XCTAssertEqual(detect([right, .init(target: .video, wrist: far)]), .detected(.spotify))
        XCTAssertEqual(detect([right]), .unassigned)
        XCTAssertEqual(detect([right, .init(target: .video, wrist: near)]), .unassigned)
    }

    func testOpenPalmToleratesOneUnclearFingerButStillRequiresSpreadAndExtension() {
        let hand = palm(.left, angle: 52, wristY: 0.30)
        func obscure(_ ranges: [(finger: Int, joint: Int)]) -> VolumeHandStatus {
            var fingers = hand.fingers
            for (finger, joint) in ranges {
                fingers[finger][joint] = HandJoint(location: fingers[finger][joint].location, confidence: 0.15)
            }
            return KnobHand.detect([PalmObservation(wrist: hand.wrist, fingers: fingers, arms: hand.arms)]).status
        }
        XCTAssertEqual(obscure([(1, 2), (3, 3)]), .detected(.video))
        XCTAssertEqual(obscure([(2, 3), (3, 3)]), .partial(.video))
        XCTAssertEqual(obscure([(4, 3)]), .partial(.video))
        XCTAssertEqual(KnobHand.detect([palm(.left, angle: 52, isCurled: true)]).status, .closed(.video))
    }

    func testHandFeedbackIdentifiesIncompleteClosedTurnedAndAmbiguousPoses() {
        let left = palm(.left, angle: 5)
        let low = palm(.right, angle: 0, wristY: 0.40)
        XCTAssertEqual(KnobHand.detect([palm(.left, angle: 0, hasBody: false)]).status, .unassigned)
        XCTAssertEqual(KnobHand.detect([left, low]).status, .ambiguous)
        XCTAssertEqual(KnobHand.detect([low]).status, .detected(.spotify))
        XCTAssertEqual(KnobHand.detect([palm(.left, angle: 0, hasRingJoint: false)]).status, .partial(.video))
        XCTAssertEqual(KnobHand.detect([palm(.right, angle: -40, isBackFacing: true)]).status, .turnedAway(.spotify))
        XCTAssertEqual(KnobHand.detect([palm(.left, angle: 35, widthScale: 0.30)]).status, .turnedAway(.video))
        XCTAssertEqual(KnobHand.detect([palm(.left, angle: 50, isCurled: true)]).status, .closed(.video))
        XCTAssertEqual(KnobHand.detect([palm(.right, angle: -32, isSpread: false)]).status, .closed(.spotify))
        XCTAssertEqual(KnobHand.detect([]).status, .none)
    }

    func testOpenPalmIsRecognizedAcrossFrameAndCanStartAtAnyRotation() throws {
        for x in [0.15, 0.50, 0.85] {
            for y in [0.12, 0.50, 0.78] {
                for angle in [-100.0, -50, 0, 50, 100] {
                    let hand = try XCTUnwrap(measure(.left, angle: angle, x: x, wristY: y))
                    XCTAssertEqual(hand.angle, radians(angle), accuracy: 0.001)
                    var gesture = VolumeGesture()
                    let updates = (0...8).map { gesture.update(hand: hand, time: Double($0) / 30, age: 0.02) }
                    XCTAssertEqual(updates.last?.target, .video)
                    XCTAssertTrue(updates.allSatisfy { $0.delta == 0 && $0.rotation == 0 })
                }
            }
        }
    }

    func testStableNeutralJitterAndIncrementalTurnsForBothHands() {
        for target in [VolumeTarget.video, .spotify] {
            for direction in [1.0, -1.0] {
                var gesture = VolumeGesture()
                var time = 0.0
                let settle = drive([0, 2, -2, 1, 0, 1, -1, 0], target: target, time: &time, gesture: &gesture)
                XCTAssertEqual(settle.last?.target, target)
                XCTAssertTrue(settle.allSatisfy { $0.delta == 0 })
                let turn = drive([3, 8, 13, 18, 23, 28, 31, 31, 31, 31, 31].map { $0 * direction },
                                 target: target, time: &time, gesture: &gesture)
                let emitted = turn.map(\.delta).filter { $0 != 0 }
                XCTAssertFalse(emitted.isEmpty)
                XCTAssertTrue(emitted.allSatisfy { $0 == Int(direction) * 5 })
                let stationary = drive(Array(repeating: 31 * direction, count: 20), target: target, time: &time, gesture: &gesture)
                XCTAssertTrue(stationary.allSatisfy { $0.delta == 0 })
            }
        }
    }

    func testStartingToTurnDuringAcquisitionNeverEmitsACatchUpStep() {
        var gesture = VolumeGesture()
        var time = 0.0
        let approaching = drive([0, 3, 6, 9, 12, 15, 18], time: &time, gesture: &gesture)
        XCTAssertEqual(approaching.last?.target, .video)
        XCTAssertTrue(approaching.allSatisfy { $0.delta == 0 && $0.rotation == 0 })
        let turn = drive([22, 26, 31, 36, 40, 45], time: &time, gesture: &gesture)
        XCTAssertTrue(turn.contains { $0.delta == 5 })
    }

    func testLossStaleFrameFastFlipAndHandSwitchCannotCarryVolume() {
        var gesture = VolumeGesture()
        var time = 0.0
        _ = drive(Array(repeating: 0, count: 8), time: &time, gesture: &gesture)
        time += 1.0 / 30
        XCTAssertEqual(gesture.update(hand: nil, status: .closed(.video), time: time, age: 0).delta, 0)
        let high = drive(Array(repeating: 75, count: 10), time: &time, gesture: &gesture)
        XCTAssertTrue(high.prefix(6).allSatisfy { $0.target == nil && $0.delta == 0 })
        XCTAssertEqual(high.last?.target, .video)
        let reacquired = drive(Array(repeating: 12, count: 8), time: &time, gesture: &gesture)
        XCTAssertEqual(reacquired.last?.target, .video)
        XCTAssertTrue(reacquired.allSatisfy { $0.delta == 0 })
        XCTAssertNil(gesture.update(hand: .init(target: .video, angle: radians(25)), time: time, age: 0.17).target)
        _ = drive(Array(repeating: 0, count: 8), time: &time, gesture: &gesture)
        let jump = drive([65], time: &time, gesture: &gesture)
        XCTAssertNil(jump.last?.target)
        let switchHand = drive(Array(repeating: 1, count: 8), target: .spotify, time: &time, gesture: &gesture)
        XCTAssertEqual(switchHand.last?.target, .spotify)
        XCTAssertTrue(switchHand.allSatisfy { $0.delta == 0 })
    }

    func testKnobTracksSignedTwistAcrossWrapAndFreezesSafelyOnBriefLoss() throws {
        var gesture = VolumeGesture()
        var time = 0.0
        _ = drive(Array(repeating: 170, count: 8), time: &time, gesture: &gesture)
        let turn = drive([173, 177, -179, -176, -173, -170, -169], time: &time, gesture: &gesture)
        let before = try XCTUnwrap(turn.last)
        XCTAssertGreaterThan(before.rotation, radians(12))
        XCTAssertLessThan(before.rotation, radians(22))
        XCTAssertTrue(turn.contains { $0.delta == 5 })
        time += 1.0 / 30
        let gap = gesture.update(hand: nil, status: .partial(.video), time: time, age: 0.02)
        XCTAssertNil(gap.target)
        XCTAssertEqual(gap.checkingTarget, .video)
        XCTAssertEqual(gap.rotation, before.rotation)
        XCTAssertEqual(gap.delta, 0)
        let recovered = try XCTUnwrap(drive([-164], time: &time, gesture: &gesture).last)
        XCTAssertEqual(recovered.target, .video)
        XCTAssertEqual(recovered.rotation, before.rotation)
        XCTAssertNotEqual(recovered.engagement, before.engagement)
        XCTAssertEqual(recovered.delta, 0)
        let turnBack = drive([-166, -169, -172, -175, -179, 178, 176], time: &time, gesture: &gesture)
        XCTAssertLessThan(try XCTUnwrap(turnBack.last?.rotation), radians(3))
        XCTAssertTrue(turnBack.contains { $0.delta == -5 })

        time += 1.0 / 30
        let backOfHand = gesture.update(hand: nil, status: .turnedAway(.video), time: time, age: 0.02)
        XCTAssertNil(backOfHand.checkingTarget)
        XCTAssertEqual(backOfHand.rotation, 0)
        XCTAssertEqual(backOfHand.delta, 0)
    }

    func testWraparoundAndVolumeLimits() {
        XCTAssertEqual(VolumeGesture.wrapped(radians(-358)), radians(2), accuracy: 0.0001)
        XCTAssertEqual(VolumeGesture.wrapped(radians(358)), radians(-2), accuracy: 0.0001)
        XCTAssertEqual(VolumeTarget.level(98, adjustedBy: 5), 100)
        XCTAssertEqual(VolumeTarget.level(2, adjustedBy: -5), 0)
    }

    private func drive(_ degrees: [Double], target: VolumeTarget = .video, time: inout Double,
                       gesture: inout VolumeGesture) -> [VolumeGesture.Update] {
        degrees.map { angle in
            time += 1.0 / 30
            let side: HandChirality = target == .video ? .left : .right
            return gesture.update(hand: measure(side, angle: angle), time: time, age: 0.02)
        }
    }

    private func measure(_ chirality: HandChirality, angle: Double, x: Double = 0.5,
                         wristY: Double = 0.65, confidence: Double = 1, bodyWristOffset: Double = 0,
                         hasSecondHand: Bool = false) -> KnobHand? {
        let primary = palm(chirality, angle: angle, x: x, wristY: wristY, confidence: confidence,
                           bodyWristOffset: bodyWristOffset)
        return KnobHand.detect(hasSecondHand ? [primary, primary] : [primary]).hand
    }

    private func palm(_ chirality: HandChirality, angle: Double, x: Double = 0.5, wristY: Double = 0.65,
                      confidence: Double = 1, bodyWristOffset: Double = 0, hasBody: Bool = true,
                      hasRingJoint: Bool = true, isBackFacing: Bool = false, isCurled: Bool = false,
                      isSpread: Bool = true, widthScale: Double = 1) -> PalmObservation {
        let wrist = HandJoint(location: CGPoint(x: x, y: wristY), confidence: confidence)
        let a = radians(angle)
        let anatomicalSign = chirality == .right ? 1.0 : -1.0
        let sign = isBackFacing ? -anatomicalSign : anatomicalSign
        func joint(_ width: Double, _ height: Double, confidence: Double = 1) -> HandJoint {
            let offset = sign * width * widthScale
            return HandJoint(location: CGPoint(x: x + sin(a) * height + cos(a) * offset,
                                               y: wristY + cos(a) * height - sin(a) * offset),
                             confidence: confidence)
        }
        let arms = hasBody ? VolumeTarget(hand: chirality).map { target in
            [PalmArm(target: target, wrist: HandJoint(location: CGPoint(x: x + bodyWristOffset, y: wristY), confidence: 1))]
        } ?? [] : []
        let thumb = [joint(-0.020, 0.035), joint(-0.042, 0.059), joint(-0.057, 0.080), joint(-0.071, 0.106)]
        let fingers = [-0.036, -0.012, 0.012, 0.036].map { base in
            let splay = isSpread ? 1.55 : 1.0
            return [joint(base, 0.10, confidence: base == 0.012 && !hasRingJoint ? 0 : 1),
                    joint(base * (1 + (splay - 1) / 3), 0.138),
                    joint(base * (1 + (splay - 1) * 2 / 3), isCurled ? 0.137 : 0.166),
                    joint(base * splay, isCurled ? 0.118 : 0.187)]
        }
        return PalmObservation(wrist: wrist, fingers: [thumb] + fingers, arms: arms)
    }

    private func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
}
