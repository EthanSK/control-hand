import XCTest
@testable import ControlHand

final class PointerFeatureTests: XCTestCase {
    func testStandardAndLegacyPreferenceArgumentsCannotCreatePointerTracker() {
        let ordinaryLaunches = [
            ["ControlHand"],
            ["ControlHand", "-pointerControlsEnabled", "YES", "-isPointerEnabled", "YES"],
            ["ControlHand", "--check-camera"]
        ]
        for launch in ordinaryLaunches {
            let flags = ControlHandFeatures(arguments: launch)
            XCTAssertFalse(flags.pointerControlsAvailable)
            let pipeline = HandTrackingPipeline(features: flags)
            pipeline.setPointerEnabled(true)
            XCTAssertFalse(pipeline.hasPointerTracking)
        }
    }

    func testExplicitLaunchFlagPreservesOptInPointerTracker() {
        let flags = ControlHandFeatures(arguments: ["ControlHand", "--enable-pointer-controls"])
        XCTAssertTrue(flags.pointerControlsAvailable)
        XCTAssertTrue(HandTrackingPipeline(features: flags).hasPointerTracking)
    }
}
