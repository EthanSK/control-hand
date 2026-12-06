import AppKit
import ControlHandCore
import XCTest
@testable import ControlHand

final class VolumeOutlineTests: XCTestCase {
    @MainActor
    func testPreviewDrawsBothHandsBeforeEngagementAndOnlyTheEngagedHandInGreen() throws {
        let left = try XCTUnwrap(VolumePalmMarks(palm(at: 0.25)))
        let right = try XCTUnwrap(VolumePalmMarks(palm(at: 1.5)))
        let view = CameraPreviewNSView()
        view.frame = CGRect(x: 0, y: 0, width: 200, height: 180)
        view.layout()
        view.setPreviewMirrored(true)
        let shapes = try XCTUnwrap(view.layer?.sublayers?.compactMap { $0 as? CAShapeLayer })
        let detected = try XCTUnwrap(shapes.first { $0.lineDashPattern != nil })
        let engaged = try XCTUnwrap(shapes.first { $0.lineDashPattern == nil && $0.lineWidth == 3.5 })

        view.volumeOverlay = VolumeHandOverlay(palms: [left, right], engagedWrist: nil,
                                               frameAspectRatio: 2, cameraReceivedAt: 10)
        let bothHands = try XCTUnwrap(detected.path?.boundingBoxOfPath)
        XCTAssertGreaterThan(bothHands.width, 100)
        XCTAssertNil(engaged.path)

        view.volumeOverlay = VolumeHandOverlay(palms: [left, right], engagedWrist: left.wrist,
                                               frameAspectRatio: 2, cameraReceivedAt: 11)
        let mirrored = try XCTUnwrap(engaged.path?.boundingBoxOfPath)
        XCTAssertLessThan(mirrored.midX, try XCTUnwrap(detected.path?.boundingBoxOfPath.midX))
        view.setPreviewMirrored(false)
        let unmirrored = try XCTUnwrap(engaged.path?.boundingBoxOfPath)
        XCTAssertEqual(mirrored.midX + unmirrored.midX, 200, accuracy: 0.01)
        XCTAssertEqual(mirrored.midY, unmirrored.midY, accuracy: 0.01)
        view.volumeOverlay = nil
        XCTAssertNil(detected.path)
        XCTAssertNil(engaged.path)
    }

    func testPartialAndClosedHandsCanDrawWithoutQualifyingForVolume() throws {
        let unclear = palm(at: 0.25, confidence: 0.2)
        let tip = HandJoint(location: CGPoint(x: 0.45, y: 0.7), confidence: 0.7)
        let partialHand = PalmObservation(wrist: unclear.wrist, fingers: [[unclear.wrist, tip]], arms: [])
        let partial = try XCTUnwrap(VolumePalmMarks(partialHand))
        let overlay = VolumeHandOverlay(palms: [partial], engagedWrist: nil, frameAspectRatio: 2, cameraReceivedAt: 8)
        XCTAssertTrue(overlay.canDraw(onFrameReceivedAt: 8))
        XCTAssertFalse(overlay.canDraw(onFrameReceivedAt: 8.16))
        XCTAssertFalse(overlay.paths(project: { $0 }).detected.isEmpty)
        XCTAssertTrue(overlay.paths(project: { $0 }).engaged.isEmpty)
        XCTAssertNil(KnobHand.detect([partialHand]).hand)
        let closed = palm(at: 0.25, wristY: 0.35, isSpread: false)
        XCTAssertEqual(KnobHand.detect([closed]).status, .closed(.video))
        let closedMarks = try XCTUnwrap(VolumePalmMarks(closed))
        let closedOverlay = VolumeHandOverlay(palms: [closedMarks], engagedWrist: nil,
                                              frameAspectRatio: 2, cameraReceivedAt: 12)
        XCTAssertFalse(closedOverlay.paths(project: { $0 }).detected.isEmpty)
        let lost = VolumeHandOverlay(palms: [], engagedWrist: nil, frameAspectRatio: 2, cameraReceivedAt: 8)
        XCTAssertFalse(lost.canDraw(onFrameReceivedAt: 8))
    }

    func testOutlineDefaultsOnAndPreferenceDoesNotChangeGestureOutput() throws {
        let suite = "ControlHandOutlineTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preference = HandOutlinePreference(defaults: defaults)
        XCTAssertTrue(preference.isVisible)
        let withOutline = inputSequence()
        preference.save(false)
        XCTAssertFalse(HandOutlinePreference(defaults: try XCTUnwrap(UserDefaults(suiteName: suite))).isVisible)
        let withoutOutline = inputSequence()
        XCTAssertTrue(withoutOutline.contains(5))
        XCTAssertEqual(withOutline, withoutOutline)
        preference.save(true)
        XCTAssertTrue(HandOutlinePreference(defaults: defaults).isVisible)
    }

    private func inputSequence() -> [Int] {
        var gesture = VolumeGesture()
        let angles: [Double] = [0, 0, 0, 0, 0, 0, 0, 0, 5, 10, 15, 20, 26, 30, 35]
        return angles.enumerated().map { step, angle in
            let observation = palm(at: 0.25, angle: angle * .pi / 180)
            let hand = KnobHand.detect([observation]).hand
            return gesture.update(hand: hand, time: Double(step) / 30, age: 0.015).delta
        }
    }

    private func palm(at x: Double, angle: Double = 0, confidence: Double = 1, wristY: Double = 0.6,
                      isSpread: Bool = true) -> PalmObservation {
        let wrist = HandJoint(location: CGPoint(x: x, y: wristY), confidence: confidence)
        func joint(_ offset: Double, _ height: Double) -> HandJoint {
            .init(location: CGPoint(x: x + sin(angle) * height - offset * cos(angle),
                                    y: wristY + cos(angle) * height + offset * sin(angle)),
                  confidence: confidence)
        }
        let thumb = [joint(-0.020, 0.035), joint(-0.042, 0.059), joint(-0.057, 0.080), joint(-0.071, 0.106)]
        let fingers = [-0.03, -0.01, 0.01, 0.03].map { base in
            let end = isSpread ? base * 1.5 : base
            return [joint(base, 0.1), joint(base, 0.138), joint((base + end) / 2, 0.166), joint(end, 0.187)]
        }
        return PalmObservation(wrist: wrist, fingers: [thumb] + fingers, arms: [PalmArm(target: .video, wrist: wrist)])
    }
}
