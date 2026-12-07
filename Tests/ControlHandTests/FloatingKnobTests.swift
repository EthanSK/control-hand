import ControlHandCore
import XCTest
@testable import ControlHand

/// Timing rules for the floating corner knobs, driven with synthetic frame times; no windows,
/// camera or volume output. — Claude Opus 5.5
final class FloatingKnobTests: XCTestCase {
    func testKnobAppearsOnlyOnceATwistChangesVolume() {
        var activity = FloatingKnobActivity()
        activity.update(status: .detected(.video), step: nil, at: 0)
        activity.update(status: .engaged(.video), step: nil, at: 0.2)
        XCTAssertFalse(activity.isVisible(.video, at: 0.2), "An engaged palm held still isn't changing volume")

        activity.update(status: .engaged(.video), step: (.video, 5), at: 0.4)
        XCTAssertTrue(activity.isVisible(.video, at: 0.4))
        XCTAssertFalse(activity.isVisible(.spotify, at: 0.4))
        XCTAssertEqual(activity.direction(.video, at: 0.4), 1)
    }

    func testKnobStaysForTheWholeTwistThenFadesAfterTheLinger() {
        var activity = FloatingKnobActivity()
        activity.update(status: .engaged(.spotify), step: (.spotify, -5), at: 1)
        // Still twisting slowly between steps: stays up, arrow clears once steps pause.
        activity.feed(.engaged(.spotify), from: 1, to: 3)
        XCTAssertTrue(activity.isVisible(.spotify, at: 3))
        XCTAssertEqual(activity.direction(.spotify, at: 3), 0)
        XCTAssertEqual(activity.direction(.spotify, at: 1.1), -1)

        // Hand lowered: lingers briefly, then hides.
        activity.update(status: .none, step: nil, at: 3.1)
        XCTAssertTrue(activity.isVisible(.spotify, at: 3 + FloatingKnobActivity.linger - 0.01))
        XCTAssertFalse(activity.isVisible(.spotify, at: 3 + FloatingKnobActivity.linger))
    }

    func testANewTwistMustStepAgainBeforeTheKnobReturns() {
        var activity = FloatingKnobActivity()
        activity.update(status: .engaged(.video), step: (.video, 5), at: 0)
        activity.feed(.none, from: 0, to: 5)
        activity.update(status: .engaged(.video), step: nil, at: 5)
        XCTAssertFalse(activity.isVisible(.video, at: 5))
    }

    /// Regression: the live left-hand log showed engaged → checking → engaged blips mid-twist.
    /// The brief check is the same twist, so the knob must stay up without a fresh step.
    func testABriefCheckingBlipKeepsTheKnobUp() {
        var activity = FloatingKnobActivity()
        activity.update(status: .engaged(.video), step: (.video, 5), at: 0)
        activity.feed(.engaged(.video), from: 0, to: 1.0)
        activity.feed(.checking(.video), from: 1.0, to: 1.1)
        activity.feed(.engaged(.video), from: 1.1, to: 2.5)
        XCTAssertTrue(activity.isVisible(.video, at: 2.5))
        // The other hand's check isn't this twist.
        activity.feed(.checking(.spotify), from: 2.5, to: 4)
        XCTAssertFalse(activity.isVisible(.video, at: 2.55 + FloatingKnobActivity.linger))
    }

    /// A longer loss that fully resets the gesture, then re-acquires the same hand while the
    /// knob is still showing, carries on the same knob.
    func testAShortFullResetWithinTheLingerKeepsTheKnobUp() {
        var activity = FloatingKnobActivity()
        activity.update(status: .engaged(.video), step: (.video, -5), at: 0)
        activity.feed(.partial(.video), from: 0, to: 0.4)
        activity.feed(.detected(.video), from: 0.4, to: 0.9)
        activity.feed(.engaged(.video), from: 0.9, to: 2.4)
        XCTAssertTrue(activity.isVisible(.video, at: 2.4))
    }

    func testBothHandsKeepIndependentKnobs() {
        var activity = FloatingKnobActivity()
        activity.update(status: .engaged(.video), step: (.video, 5), at: 0)
        activity.update(status: .engaged(.spotify), step: (.spotify, -5), at: 0.5)
        XCTAssertTrue(activity.isVisible(.video, at: 0.5), "The left knob lingers while the right one starts")
        XCTAssertTrue(activity.isVisible(.spotify, at: 0.5))
        XCTAssertEqual(activity.direction(.video, at: 0.5), 1)
        XCTAssertEqual(activity.direction(.spotify, at: 0.5), -1)
    }

    func testNextChangeSchedulesTheFadeWhenFramesStop() {
        var activity = FloatingKnobActivity()
        XCTAssertNil(activity.nextChange(after: 0))
        activity.update(status: .engaged(.video), step: (.video, 5), at: 2)
        XCTAssertEqual(activity.nextChange(after: 2), 2 + FloatingKnobActivity.directionHold)
        XCTAssertEqual(activity.nextChange(after: 2.7), 2 + FloatingKnobActivity.linger)
        XCTAssertNil(activity.nextChange(after: 4))
    }

    func testLeftHandIsTopLeftAndRightHandIsTopRight() {
        XCTAssertEqual(KnobCorner(.video), .topLeft)
        XCTAssertEqual(KnobCorner(.spotify), .topRight)
        XCTAssertEqual(VolumeTarget(hand: .left), .video)
        XCTAssertEqual(VolumeTarget(hand: .right), .spotify)
    }
}

private extension FloatingKnobActivity {
    /// Feeds stepless frames at the camera's 30 per second, like AppModel does.
    mutating func feed(_ status: VolumeHandStatus, from start: TimeInterval, to end: TimeInterval) {
        var time = start + 1.0 / 30
        while time <= end + 1e-9 {
            update(status: status, step: nil, at: time)
            time += 1.0 / 30
        }
    }
}
