// Unit tests for hold-still clicking. Run with scripts/test.sh. Frames, times and pointer
// positions are synthetic, so no camera, Vision or real mouse event is involved. Frames are
// 1/32 s apart, which is exact in binary, so time boundaries are tested without rounding.
// Defaults at 1× Speed: 0.2 s pause, one-second repeats, 8-point stillness, 24-point arming. — Claude Opus 5.5
import CoreGraphics
import Testing
@testable import ControlHandCore

struct HoldStillClickTrackerTests {
    // MARK: No activation click

    @Test func stillPinchNeverClicks() {
        var pointer = SyntheticPointer()
        #expect(pointer.pinch().state == .needsMovement)
        #expect(pointer.holdStill(for: 5).isEmpty)
        // Movement short of the arming travel isn't deliberate enough either.
        pointer.move(dx: 20)
        #expect(pointer.holdStill(for: 2).isEmpty)
        #expect(pointer.pinch().state == .needsMovement)
    }

    // MARK: Timing

    @Test func firstClickWaitsForTheFullPause() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        let restStart = pointer.time
        let settling = pointer.pinch(at: restStart + 0.1)
        #expect(settling.click == nil)
        #expect(settling.state == .armed)
        #expect(pointer.pinch(at: restStart + 0.199).click == nil)
        let due = pointer.pinch(at: restStart + HoldStillClickConfig().pause)
        #expect(due.click == .first)
        #expect(due.state == .repeating)
    }

    @Test func clicksOnTheFirstFrameAfterThePause() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        let restStart = pointer.time
        // 6/32 s is short of 0.2 s; 7/32 s is the first frame past it.
        #expect(pointer.holdStill(for: 0.25) == [Click(kind: .first, time: restStart + 7 * frame)])
    }

    @Test func stillnessRepeatsEverySecondFromTheActualClick() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        let first = pointer.holdStill(for: 0.25)
        #expect(first.map(\.kind) == [.first])
        guard let firstAt = first.first?.time else { return }
        let repeats = pointer.holdStill(for: 3.5)
        #expect(repeats == [Click(kind: .repeated, time: firstAt + 1),
                            Click(kind: .repeated, time: firstAt + 2),
                            Click(kind: .repeated, time: firstAt + 3)])
    }

    @Test func lateRepeatFrameClicksOnceAndRetimesFromIt() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        guard let firstAt = pointer.holdStill(for: 0.25).first?.time else {
            Issue.record("expected a first click")
            return
        }
        #expect(pointer.holdStill(for: 29 * frame).isEmpty)
        // The next frame arrives 0.125 s later, past the one-second mark but within the allowed
        // gap. It clicks once, with no catch-up.
        let late = pointer.pinch(at: firstAt + 1.0625)
        #expect(late.click == .repeated)
        // The next repeat is a second after the late click, not two seconds after the first.
        #expect(pointer.holdStill(for: 1.1) == [Click(kind: .repeated, time: firstAt + 2.0625)])
    }

    @Test func aSlowCameraDroppingAFrameStillClicks() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        let restStart = pointer.time
        // 16 fps with one frame dropped: gaps of 1/16 s and 1/8 s, both within 0.15 s.
        pointer.pinch(at: restStart + 0.0625)
        #expect(pointer.pinch(at: restStart + 0.1875).click == nil)
        #expect(pointer.pinch(at: restStart + 0.25).click == .first)
    }

    // MARK: Jitter and drift

    @Test func jitterWithinTheStillnessCircleStillClicksOnTime() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        let rest = pointer.cursor
        let restStart = pointer.time
        // Webcam-like wobble on both axes, each position under 8 points from where it settled.
        let wobble = [CGVector(dx: 5, dy: 0), CGVector(dx: 2, dy: 4), CGVector(dx: -3, dy: -5),
                      CGVector(dx: 6, dy: 3), CGVector(dx: -5, dy: 4), CGVector(dx: 0, dy: 7)]
        for offset in wobble {
            #expect(pointer.pinch(to: CGPoint(x: rest.x + offset.dx, y: rest.y + offset.dy)).click == nil)
        }
        let click = pointer.pinch(to: CGPoint(x: rest.x - 4, y: rest.y - 4))
        #expect(click.click == .first)
        #expect(pointer.time == restStart + 7 * frame)
    }

    @Test func steadyDriftNeverClicksUntilThePointerStops() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        // 2 points a frame is 64 points a second, faster than 8 points per 0.2 s.
        for _ in 0..<96 {
            #expect(pointer.pinch(dx: 2, dy: 0.5).click == nil)
        }
        #expect(pointer.holdStill(for: 0.25).map(\.kind) == [.first])
    }

    // MARK: Retargeting

    @Test func movingStopsRepeatsAndASmallRetargetClicksAtTheNewTarget() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        #expect(pointer.holdStill(for: 0.25).map(\.kind) == [.first])
        #expect(pointer.holdStill(for: 0.5).isEmpty)
        // 10 points: past the stillness circle, short of the 24 points the first click needed.
        let retarget = pointer.pinch(dx: 10)
        #expect(retarget.state == .armed)
        let retargetAt = pointer.time
        // The old target's repeat never fires; the new target gets its own click and repeats.
        #expect(pointer.holdStill(for: 1.5) == [Click(kind: .first, time: retargetAt + 7 * frame),
                                                Click(kind: .repeated, time: retargetAt + 7 * frame + 1)])
    }

    // MARK: Release, loss and reset

    @Test func releasingCancelsAndTheNextPinchMustMoveFirst() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        #expect(pointer.pinch().state == .armed)
        #expect(pointer.open() == .off)
        // Pinching again where the hand already is must not click.
        pointer.pinch()
        #expect(pointer.holdStill(for: 2).isEmpty)
    }

    @Test func releasingStopsRepeats() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        #expect(pointer.holdStill(for: 0.25).map(\.kind) == [.first])
        #expect(pointer.open() == .off)
        pointer.pinch()
        #expect(pointer.holdStill(for: 3).isEmpty)
    }

    @Test func resetForgetsAPendingClick() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        pointer.tracker.reset()
        #expect(pointer.holdStill(for: 2).isEmpty)
    }

    // MARK: Missing, stale and unreadable frames

    @Test func aCameraGapCancelsAndNeedsFreshMovement() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        // Past the pause, but nothing was seen in between.
        let afterGap = pointer.pinch(at: pointer.time + 0.25)
        #expect(afterGap.click == nil)
        #expect(afterGap.reset == .frameGap)
        #expect(pointer.holdStill(for: 2).isEmpty)
    }

    @Test func aCameraGapEndsRepeatsWithoutAMissedClick() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        #expect(pointer.holdStill(for: 0.25).map(\.kind) == [.first])
        #expect(pointer.holdStill(for: 0.5).isEmpty)
        // This frame is past the repeat's due time, but it follows a gap: no delayed click.
        let afterGap = pointer.pinch(at: pointer.time + 0.6)
        #expect(afterGap.click == nil)
        #expect(afterGap.reset == .frameGap)
        #expect(pointer.holdStill(for: 3).isEmpty)
    }

    @Test func aProcessingStallCountsAsAGap() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        // Camera times stay evenly spaced, but this frame is handled 0.2 s later than the last.
        pointer.hostOffset += 0.2
        let stalled = pointer.pinch()
        #expect(stalled.reset == .frameGap)
        #expect(pointer.holdStill(for: 2).isEmpty)
    }

    @Test func framesTooOldWhenProcessedNeverClick() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        let late = pointer.pinch(age: 0.3)
        #expect(late.reset == .lateFrame)
        #expect(late.click == nil)

        var alwaysLate = SyntheticPointer()
        alwaysLate.age = 0.3
        alwaysLate.pinch()
        alwaysLate.move(dx: 40)
        #expect(alwaysLate.holdStill(for: 2).isEmpty)
        #expect(alwaysLate.pinch().reset == .lateFrame)
    }

    @Test func repeatedOrBackwardFrameTimesCancel() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        let duplicate = pointer.pinch(at: pointer.time)
        #expect(duplicate.reset == .outOfOrderTime)
        #expect(pointer.holdStill(for: 1).isEmpty)

        pointer.move(dx: 40)
        let backwards = pointer.pinch(at: pointer.time - 1)
        #expect(backwards.reset == .outOfOrderTime)
        #expect(backwards.click == nil)
        // Frames continuing from the new time recover, but only after fresh movement.
        #expect(pointer.holdStill(for: 1).isEmpty)
        pointer.move(dx: 40)
        #expect(pointer.holdStill(for: 0.25).map(\.kind) == [.first])
    }

    @Test func unreadableFrameTimesCancel() {
        let badTimes: [(capturedAt: Double?, processedAt: Double?, age: Double?)] = [
            (.nan, nil, nil),
            (nil, .infinity, nil),
            (nil, nil, .nan),
            // Processed before it was captured: the clocks disagree.
            (nil, nil, -0.01),
        ]
        for bad in badTimes {
            var pointer = SyntheticPointer()
            pointer.pinch()
            pointer.move(dx: 40)
            let update = pointer.pinch(capturedAt: bad.capturedAt, processedAt: bad.processedAt, age: bad.age)
            #expect(update.reset == .unreadableTime)
            #expect(update.click == nil)
            #expect(pointer.holdStill(for: 1).isEmpty)
        }
    }

    // A perfectly still pointer on advancing camera frames is the requested gesture, not a
    // frozen-image fault. Found and fixed by GPT-6.1 Sol.
    @Test func freshFramesWithIdenticalPositionsClickAndRepeat() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        let settledAt = pointer.cursor
        #expect(pointer.holdStill(for: 2.25).map(\.kind) == [.first, .repeated, .repeated])
        #expect(pointer.cursor == settledAt)
    }

    // MARK: Physical mouse

    @Test func aHeldMouseButtonCancelsAndBlocksClicks() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        #expect(pointer.holdStill(for: 0.25).map(\.kind) == [.first])
        let held = pointer.pinch(isButtonHeld: true)
        #expect(held.reset == .buttonHeld)
        // Held past the next repeat's due time: still nothing.
        for _ in 0..<40 {
            #expect(pointer.pinch(isButtonHeld: true).click == nil)
        }
        // After letting go, the hand must move again.
        #expect(pointer.holdStill(for: 2).isEmpty)
    }

    @Test func physicalMouseMovementCancelsAndStartsFromTheRealCursor() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        // Ethan nudges the real mouse between frames.
        pointer.cursor.x += 30
        let nudged = pointer.pinch()
        #expect(nudged.reset == .outsideMovement)
        #expect(nudged.click == nil)
        #expect(pointer.holdStill(for: 2).isEmpty)
        // Fresh pinch movement from the new position clicks there.
        pointer.move(dx: 40)
        #expect(pointer.holdStill(for: 0.25).map(\.kind) == [.first])
    }

    @Test func aOnePointEdgeCorrectionIsNotMouseMovement() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        // macOS kept the cursor a point inside the display edge.
        pointer.cursor.x -= 1
        #expect(pointer.pinch().reset == nil)
        #expect(pointer.holdStill(for: 0.25).map(\.kind) == [.first])
    }

    @Test func pushingIntoAScreenEdgeCountsAsMoving() {
        var pointer = SyntheticPointer()
        pointer.pinch()
        pointer.move(dx: 40)
        let edge = pointer.cursor
        // The hand keeps moving right, but the display edge holds the cursor in place.
        for _ in 0..<32 {
            #expect(pointer.pinch(dx: 10, target: edge).click == nil)
        }
        // Once the hand stops, the click lands at the edge.
        #expect(pointer.holdStill(for: 0.25).map(\.kind) == [.first])
        #expect(pointer.cursor == edge)
    }

    // MARK: Speed

    @Test func distancesScaleWithSpeed() {
        // At 2×, tremor is doubled in points too: 40 points isn't enough to arm, and a
        // 12-point wobble still counts as still once armed.
        var fast = SyntheticPointer()
        fast.speed = 2
        fast.pinch()
        fast.move(dx: 40)
        #expect(fast.holdStill(for: 1).isEmpty)
        fast.move(dx: 80)
        let rest = fast.cursor
        for _ in 0..<3 {
            fast.pinch(to: CGPoint(x: rest.x + 12, y: rest.y))
            fast.pinch(to: rest)
        }
        #expect(fast.pinch().click == .first)

        // Slow speeds stop scaling at half size: 4-point stillness, 12-point arming.
        var slow = SyntheticPointer()
        slow.speed = 0.25
        slow.pinch()
        slow.move(dx: 20)
        #expect(slow.holdStill(for: 0.25).map(\.kind) == [.first])
    }
}

private let frame = 1.0 / 32

private struct Click: Equatable {
    let kind: HoldStillClick
    let time: Double
}

/// Drives the tracker the way the pipeline does: one frame every 1/32 s, with the cursor
/// following each pinch step. Host time runs on a different origin from camera time. — Claude Opus 5.5
private struct SyntheticPointer {
    var tracker = HoldStillClickTracker()
    var time = 10.0
    var cursor = CGPoint(x: 500, y: 400)
    var speed = 1.0
    var age = frame
    var hostOffset = 5000.0

    /// Sends one pinching frame, by default one frame later, moving the cursor by the step.
    /// `target` overrides where the cursor ends up, as a display edge would. The time overrides
    /// change only this frame's reported values. — Claude Opus 5.5
    @discardableResult
    mutating func pinch(dx: CGFloat = 0, dy: CGFloat = 0, at newTime: Double? = nil, target: CGPoint? = nil,
                        isButtonHeld: Bool = false,
                        capturedAt: Double? = nil, processedAt: Double? = nil, age: Double? = nil) -> HoldStillClickUpdate {
        time = newTime ?? time + frame
        let target = target ?? CGPoint(x: cursor.x + dx, y: cursor.y + dy)
        let pointer = HoldStillPointerSample(cursor: cursor, step: CGVector(dx: dx, dy: dy), target: target, isButtonHeld: isButtonHeld)
        let update = tracker.update(HoldStillClickFrame(capturedAt: capturedAt ?? time,
                                                        processedAt: processedAt ?? time + hostOffset,
                                                        age: age ?? self.age, speed: speed,
                                                        pointer: pointer))
        cursor = target
        return update
    }

    @discardableResult
    mutating func pinch(to point: CGPoint) -> HoldStillClickUpdate {
        pinch(dx: point.x - cursor.x, dy: point.y - cursor.y)
    }

    /// One frame with the pinch released. — Claude Opus 5.5
    mutating func open() -> HoldStillClickUpdate {
        time += frame
        return tracker.update(HoldStillClickFrame(capturedAt: time, processedAt: time + hostOffset, age: age,
                                                  speed: speed, pointer: nil))
    }

    /// Moves right over four frames. Steps above the stillness radius each count as movement. — Claude Opus 5.5
    mutating func move(dx distance: CGFloat) {
        for _ in 0..<4 {
            pinch(dx: distance / 4)
        }
    }

    /// Sends still frames for `duration` seconds and returns every click. — Claude Opus 5.5
    mutating func holdStill(for duration: Double) -> [Click] {
        let end = time + duration
        var clicks: [Click] = []
        while time + frame <= end {
            if let click = pinch().click {
                clicks.append(Click(kind: click, time: time))
            }
        }
        return clicks
    }
}
