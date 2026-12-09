import XCTest
@testable import ControlHand

/// Checks idle cost, immediate fast tracking, overload and camera/mode changes without
/// starting a camera or sending volume/pointer events. — GPT-6.1 Sol
final class HandScanSchedulerTests: XCTestCase {
    func testIdleScansUseBackgroundPriorityAndHandsKeepInteractiveTracking() {
        var scheduler = HandScanScheduler()
        XCTAssertTrue(scheduler.begin(at: 0, generation: 1, epoch: 0))
        XCTAssertEqual(scheduler.processingQoS, .background)
        scheduler.finish(at: 0, hasHand: true, hasVisionError: false)

        XCTAssertTrue(scheduler.begin(at: 0.03, generation: 1, epoch: 0))
        XCTAssertEqual(scheduler.processingQoS, .userInteractive)
        scheduler.finish(at: 0.03, hasHand: false, hasVisionError: false)

        XCTAssertTrue(scheduler.begin(at: 0.39, generation: 1, epoch: 0))
        XCTAssertEqual(scheduler.processingQoS, .userInteractive)
        scheduler.finish(at: 0.39, hasHand: false, hasVisionError: false)

        XCTAssertTrue(scheduler.begin(at: 0.61, generation: 1, epoch: 0))
        XCTAssertEqual(scheduler.processingQoS, .background)
    }

    func testVisionErrorsKeepInteractivePriorityAndNewModesResetIt() {
        var scheduler = HandScanScheduler()
        XCTAssertTrue(scheduler.begin(at: 0, generation: 1, epoch: 0))
        scheduler.finish(at: 0, hasHand: false, hasVisionError: true)
        XCTAssertTrue(scheduler.begin(at: 0.01, generation: 1, epoch: 0))
        XCTAssertEqual(scheduler.processingQoS, .userInteractive)
        scheduler.finish(at: 0.01, hasHand: true, hasVisionError: false)

        XCTAssertTrue(scheduler.begin(at: 0.02, generation: 1, epoch: 1))
        XCTAssertEqual(scheduler.processingQoS, .background)
        scheduler.finish(at: 0.02, hasHand: true, hasVisionError: false)
        XCTAssertTrue(scheduler.begin(at: 0.03, generation: 2, epoch: 1))
        XCTAssertEqual(scheduler.processingQoS, .background)
    }

    func testEmptySceneScansFiveTimesPerSecondAtThirtyCameraFrames() {
        var scheduler = HandScanScheduler()
        var scans = 0
        for frame in 0..<300 {
            let time = Double(frame) / 30
            if scheduler.begin(at: time, generation: 1, epoch: 0) {
                scans += 1
                scheduler.finish(at: time, hasHand: false, hasVisionError: false)
            }
        }
        // Floating-point camera timestamps can put a boundary on the following frame.
        XCTAssertTrue((44...50).contains(scans), "scans: \(scans)")
    }

    func testFirstHandImmediatelyEnablesEveryFrameIncludingPartialHands() {
        var scheduler = HandScanScheduler()
        XCTAssertTrue(scheduler.begin(at: 0, generation: 1, epoch: 0))
        scheduler.finish(at: 0, hasHand: false, hasVisionError: false)
        XCTAssertFalse(scheduler.begin(at: 0.1, generation: 1, epoch: 0))
        XCTAssertTrue(scheduler.begin(at: 0.201, generation: 1, epoch: 0))
        scheduler.finish(at: 0.201, hasHand: true, hasVisionError: false)
        for frame in 7..<37 {
            let time = Double(frame) / 30
            XCTAssertTrue(scheduler.begin(at: time, generation: 1, epoch: 0))
            scheduler.finish(at: time, hasHand: true, hasVisionError: false)
        }
    }

    func testBriefOcclusionRemainsFastThenReturnsToIdle() {
        var scheduler = HandScanScheduler()
        XCTAssertTrue(scheduler.begin(at: 0, generation: 1, epoch: 0))
        scheduler.finish(at: 0, hasHand: true, hasVisionError: false)
        for time in [0.03, 0.1, 0.2, 0.3, 0.39] {
            XCTAssertTrue(scheduler.begin(at: time, generation: 1, epoch: 0))
            scheduler.finish(at: time, hasHand: false, hasVisionError: false)
        }
        XCTAssertFalse(scheduler.begin(at: 0.41, generation: 1, epoch: 0))
        XCTAssertTrue(scheduler.begin(at: 0.60, generation: 1, epoch: 0))
    }

    func testBusyVisionNeverQueuesMoreWorkAndNewRunStartsImmediately() {
        var scheduler = HandScanScheduler()
        XCTAssertTrue(scheduler.begin(at: 0, generation: 1, epoch: 0))
        XCTAssertFalse(scheduler.begin(at: 1, generation: 1, epoch: 0))
        XCTAssertFalse(scheduler.begin(at: 1, generation: 2, epoch: 0))
        scheduler.finish(at: 0, hasHand: false, hasVisionError: false)
        XCTAssertTrue(scheduler.begin(at: 0.01, generation: 2, epoch: 0))
        scheduler.finish(at: 0.01, hasHand: false, hasVisionError: false)
        XCTAssertTrue(scheduler.begin(at: 0.02, generation: 2, epoch: 1))
    }

    func testVisionFailureDoesNotSlowAnUncertainHandAndInvalidTimeIsRejected() {
        var scheduler = HandScanScheduler()
        XCTAssertFalse(scheduler.begin(at: .nan, generation: 1, epoch: 0))
        XCTAssertTrue(scheduler.begin(at: 0, generation: 1, epoch: 0))
        scheduler.finish(at: 0, hasHand: false, hasVisionError: true)
        XCTAssertTrue(scheduler.begin(at: 0.01, generation: 1, epoch: 0))
    }
}
