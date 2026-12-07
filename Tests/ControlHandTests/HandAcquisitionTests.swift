import ControlHandCore
import CoreGraphics
import XCTest
@testable import ControlHand

final class HandAcquisitionTests: XCTestCase {
    func testSoundIsOptInAndBothChoicesPersist() throws {
        let suite = "HandDetectionSoundTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preference = HandDetectionSoundPreference(defaults: defaults)
        XCTAssertFalse(preference.isEnabled)

        preference.save(true)
        let reloaded = HandDetectionSoundPreference(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertTrue(reloaded.isEnabled)
        reloaded.save(false)
        XCTAssertFalse(preference.isEnabled)
    }

    func testStableDetectionChimesOnceAndIgnoresABriefLoss() {
        var acquisition = HandAcquisition()
        XCTAssertFalse(acquisition.update(isHandVisible: true, at: 0))
        XCTAssertFalse(acquisition.update(isHandVisible: true, at: 0.09))
        XCTAssertTrue(acquisition.update(isHandVisible: true, at: 0.19))
        XCTAssertFalse(acquisition.update(isHandVisible: false, at: 0.21))
        XCTAssertFalse(acquisition.update(isHandVisible: false, at: 0.36))
        XCTAssertFalse(acquisition.update(isHandVisible: true, at: 0.37))
        XCTAssertFalse(acquisition.update(isHandVisible: true, at: 0.54))
    }

    func testSustainedLossRearmsTheNextStableDetection() {
        var acquisition = HandAcquisition()
        XCTAssertFalse(acquisition.update(isHandVisible: true, at: 1))
        XCTAssertTrue(acquisition.update(isHandVisible: true, at: 1.20))
        XCTAssertFalse(acquisition.update(isHandVisible: false, at: 1.25))
        XCTAssertFalse(acquisition.update(isHandVisible: false, at: 1.48))
        XCTAssertFalse(acquisition.update(isHandVisible: false, at: 1.68))
        XCTAssertFalse(acquisition.update(isHandVisible: true, at: 1.72))
        XCTAssertTrue(acquisition.update(isHandVisible: true, at: 1.92))
        XCTAssertFalse(acquisition.update(isHandVisible: true, at: 2.00))
    }

    func testSingleFramesAndFrameGapsCannotConfirmADetectionOrLoss() {
        var acquisition = HandAcquisition()
        XCTAssertFalse(acquisition.update(isHandVisible: true, at: 0))
        XCTAssertFalse(acquisition.update(isHandVisible: true, at: 0.70))
        XCTAssertFalse(acquisition.update(isHandVisible: true, at: 0.70))
        XCTAssertFalse(acquisition.update(isHandVisible: true, at: .nan))
        XCTAssertTrue(acquisition.update(isHandVisible: true, at: 0.90))
        XCTAssertFalse(acquisition.update(isHandVisible: false, at: 1))
        XCTAssertFalse(acquisition.update(isHandVisible: false, at: 1.5))
        XCTAssertFalse(acquisition.update(isHandVisible: true, at: 1.6))
        XCTAssertFalse(acquisition.update(isHandVisible: true, at: 1.8))
    }

    func testVisiblePalmDoesNotRequireGestureEligibility() throws {
        let wrist = HandJoint(location: CGPoint(x: 0.2, y: 0.6), confidence: 0.7)
        let firstKnuckle = HandJoint(location: CGPoint(x: 0.18, y: 0.5), confidence: 0.7)
        let secondKnuckle = HandJoint(location: CGPoint(x: 0.22, y: 0.5), confidence: 0.7)
        let partial = PalmObservation(wrist: wrist, fingers: [[], [firstKnuckle]], arms: [])
        let palm = PalmObservation(wrist: wrist, fingers: [[], [firstKnuckle], [secondKnuckle]], arms: [])
        XCTAssertFalse(try XCTUnwrap(VolumePalmMarks(partial)).hasVisiblePalm)
        XCTAssertTrue(try XCTUnwrap(VolumePalmMarks(palm)).hasVisiblePalm)
        XCTAssertNil(KnobHand.detect([palm]).hand)
    }
}
