import ControlHandCore
import XCTest
@testable import ControlHand

final class VolumeDialTests: XCTestCase {
    func testTurningEitherDialLeavesTheOtherAtItsLastAngle() {
        var positions = VolumeDialPositions()
        XCTAssertEqual(positions[.video], 0)
        XCTAssertEqual(positions[.spotify], 0)

        positions.update(0.4, for: .video)
        XCTAssertEqual(positions[.video], 0.4)
        XCTAssertEqual(positions[.spotify], 0)

        positions.update(-0.7, for: .spotify)
        XCTAssertEqual(positions[.video], 0.4)
        XCTAssertEqual(positions[.spotify], -0.7)

        positions.update(0, for: .video)
        XCTAssertEqual(positions[.video], 0)
        XCTAssertEqual(positions[.spotify], -0.7)
    }

    func testOnlyTheMatchingTargetShowsTrackingAndAmbiguousHandsLeaveBothIdle() {
        for (status, expected) in [(VolumeHandStatus.detected(.video), VolumeDialPhase.detected),
                                   (.checking(.video), .checking), (.engaged(.video), .engaged)] {
            XCTAssertEqual(phase(.video, status: status), expected)
            XCTAssertEqual(phase(.spotify, status: status), .idle)
        }
        XCTAssertEqual(phase(.spotify, status: .engaged(.spotify)), .engaged)
        XCTAssertEqual(phase(.video, status: .engaged(.spotify)), .idle)
        XCTAssertEqual(phase(.video, status: .ambiguous), .idle)
        XCTAssertEqual(phase(.spotify, status: .ambiguous), .idle)
    }

    func testUnavailableTargetDoesNotMaskTheOtherDial() {
        XCTAssertEqual(phase(.spotify, status: .engaged(.video), result: .spotifyPermission), .unavailable)
        XCTAssertEqual(phase(.video, status: .engaged(.video), result: .level(55)), .engaged)
        XCTAssertEqual(phase(.video, status: .engaged(.video), result: .noVideo), .unavailable)
        XCTAssertEqual(phase(.spotify, status: .engaged(.spotify), result: .level(35)), .engaged)
        XCTAssertEqual(phase(.video, status: .engaged(.video), isEnabled: false), .unavailable)
        XCTAssertEqual(phase(.spotify, status: .none, isEnabled: false), .unavailable)
    }

    private func phase(_ target: VolumeTarget, status: VolumeHandStatus, isEnabled: Bool = true,
                       result: VolumeOutputResult? = nil) -> VolumeDialPhase {
        VolumeDialPhase(target: target, status: status, isEnabled: isEnabled, result: result)
    }
}
