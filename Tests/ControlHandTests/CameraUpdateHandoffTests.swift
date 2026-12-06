import XCTest
@testable import ControlHand

final class CameraUpdateHandoffTests: XCTestCase {
    func testResumeIsForTheExactBuildAndCameraAndIsConsumedOnce() throws {
        let suite = "CameraUpdateHandoffTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date()
        let saved = CameraUpdateHandoff(build: "11", recordedAt: now, cameraID: "test-device",
                                        isVolumeEnabled: false, isPreviewMirrored: true)
        saved.save(in: defaults)
        let handoff = try XCTUnwrap(CameraUpdateHandoff.consume(build: "11", cameraID: "test-device", now: now, in: defaults))
        XCTAssertFalse(handoff.isVolumeEnabled)
        XCTAssertTrue(handoff.isPreviewMirrored)
        XCTAssertNil(CameraUpdateHandoff.consume(build: "11", cameraID: "test-device", now: now, in: defaults))

        saved.save(in: defaults)
        XCTAssertNil(CameraUpdateHandoff.consume(build: "12", cameraID: "test-device", now: now, in: defaults))
        saved.save(in: defaults)
        XCTAssertNil(CameraUpdateHandoff.consume(build: "11", cameraID: "different-device", now: now, in: defaults))
        saved.save(in: defaults)
        XCTAssertNil(CameraUpdateHandoff.consume(build: "11", cameraID: "test-device",
                                                 now: now.addingTimeInterval(181), in: defaults))
    }
}
