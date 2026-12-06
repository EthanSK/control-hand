// Unit tests for the pure pinch state machine. Run with scripts/test.sh. Hands are synthetic, so
// no camera, Vision or system pointer is involved. — Claude Opus 5.5
import CoreGraphics
import Testing
@testable import ControlHandCore

struct PinchMotionTrackerTests {
    // With the default config and a 0.2 hand, 1 frame height of palm motion is 3000 points,
    // and the jitter radius is 0.005 frame heights.

    @Test func pinchedHandAtStartWaitsForVisibleRelease() {
        var tracker = PinchMotionTracker()
        let first = tracker.update(hands: [makeHand(palm: start, pinchRatio: pinched)], speed: 1)
        #expect(first.phase == .waitingForRelease)
        #expect(first.event == nil)
        #expect(first.pointerDelta == .zero)

        let moved = tracker.update(hands: [makeHand(palm: start.offset(x: 0.1), pinchRatio: pinched)], speed: 1)
        #expect(moved.phase == .waitingForRelease)
        #expect(moved.pointerDelta == .zero)

        #expect(tracker.update(hands: [makeHand(palm: start, pinchRatio: open)], speed: 1).phase == .ready)
        let engaged = tracker.update(hands: [makeHand(palm: start, pinchRatio: pinched)], speed: 1)
        #expect(engaged.phase == .pinching)
        #expect(engaged.event == .engaged)
    }

    @Test func engagingTakesAnchorWithoutJumping() {
        var tracker = PinchMotionTracker()
        _ = tracker.update(hands: [makeHand(palm: start, pinchRatio: open)], speed: 1)
        // The hand moved between the open frame and the pinch frame; that must not count.
        let engaged = tracker.update(hands: [makeHand(palm: start.offset(x: 0.08, y: -0.05), pinchRatio: pinched)], speed: 1)
        #expect(engaged.event == .engaged)
        #expect(engaged.pointerDelta == .zero)
        let held = tracker.update(hands: [makeHand(palm: start.offset(x: 0.08, y: -0.05), pinchRatio: pinched)], speed: 1)
        #expect(held.pointerDelta == .zero)
    }

    @Test func handMovingRightMovesPointerRight() {
        var tracker = engagedTracker()
        let update = tracker.update(hands: [makeHand(palm: start.offset(x: 0.1), pinchRatio: pinched)], speed: 1)
        #expect(update.phase == .pinching)
        #expect(abs(update.pointerDelta.dx - 285) <= 1)
        #expect(update.pointerDelta.dy == 0)
    }

    @Test func handMovingUpMovesPointerUp() {
        var tracker = engagedTracker()
        let update = tracker.update(hands: [makeHand(palm: start.offset(y: 0.1), pinchRatio: pinched)], speed: 1)
        // CoreGraphics global y grows downward, so up is negative.
        #expect(abs(update.pointerDelta.dy + 285) <= 1)
        #expect(update.pointerDelta.dx == 0)
    }

    @Test func releaseStopsMotionSoHandCanReposition() {
        var tracker = engagedTracker()
        _ = tracker.update(hands: [makeHand(palm: start.offset(x: 0.05), pinchRatio: pinched)], speed: 1)
        let released = tracker.update(hands: [makeHand(palm: start.offset(x: 0.05), pinchRatio: open)], speed: 1)
        #expect(released.phase == .ready)
        #expect(released.event == .released)
        #expect(released.pointerDelta == .zero)

        for step in 1...10 {
            let repositioning = tracker.update(hands: [makeHand(palm: start.offset(x: 0.05 - Double(step) * 0.03), pinchRatio: open)], speed: 1)
            #expect(repositioning.phase == .ready)
            #expect(repositioning.pointerDelta == .zero)
        }
    }

    @Test func pinchBetweenThresholdsHoldsButDoesNotEngage() {
        var holding = engagedTracker()
        let loosened = holding.update(hands: [makeHand(palm: start.offset(x: 0.05), pinchRatio: betweenThresholds)], speed: 1)
        #expect(loosened.phase == .pinching)
        #expect(loosened.pointerDelta.dx > 0)

        var armed = PinchMotionTracker()
        _ = armed.update(hands: [makeHand(palm: start, pinchRatio: open)], speed: 1)
        let partial = armed.update(hands: [makeHand(palm: start, pinchRatio: betweenThresholds)], speed: 1)
        #expect(partial.phase == .ready)
        #expect(partial.event == nil)
    }

    @Test func reengagingAfterRepositioningStartsFreshAnchor() {
        var tracker = engagedTracker()
        _ = tracker.update(hands: [makeHand(palm: start, pinchRatio: open)], speed: 1)
        let elsewhere = start.offset(x: -0.3, y: 0.1)
        _ = tracker.update(hands: [makeHand(palm: elsewhere, pinchRatio: open)], speed: 1)
        let engaged = tracker.update(hands: [makeHand(palm: elsewhere, pinchRatio: pinched)], speed: 1)
        #expect(engaged.event == .engaged)
        #expect(engaged.pointerDelta == .zero)
        let moved = tracker.update(hands: [makeHand(palm: elsewhere.offset(x: 0.1), pinchRatio: pinched)], speed: 1)
        #expect(abs(moved.pointerDelta.dx - 285) <= 1)
        #expect(moved.pointerDelta.dy == 0)
    }

    @Test func losingHandMidPinchFreezesAndRequiresRelease() {
        var tracker = engagedTracker()
        let lost = tracker.update(hands: [], speed: 1)
        #expect(lost.phase == .noHand)
        #expect(lost.event == .lost)
        #expect(lost.pointerDelta == .zero)

        // The hand comes back still pinched, somewhere else: no motion and no engagement.
        let back = tracker.update(hands: [makeHand(palm: start.offset(x: 0.2), pinchRatio: pinched)], speed: 1)
        #expect(back.phase == .waitingForRelease)
        #expect(back.event == nil)
        #expect(back.pointerDelta == .zero)
        let stillPinched = tracker.update(hands: [makeHand(palm: start.offset(x: 0.25), pinchRatio: pinched)], speed: 1)
        #expect(stillPinched.pointerDelta == .zero)

        #expect(tracker.update(hands: [makeHand(palm: start.offset(x: 0.25), pinchRatio: open)], speed: 1).phase == .ready)
        let engaged = tracker.update(hands: [makeHand(palm: start.offset(x: 0.25), pinchRatio: pinched)], speed: 1)
        #expect(engaged.event == .engaged)
        #expect(engaged.pointerDelta == .zero)
    }

    @Test func openHandLossAlsoRequiresRelease() {
        var tracker = PinchMotionTracker()
        _ = tracker.update(hands: [makeHand(palm: start, pinchRatio: open)], speed: 1)
        _ = tracker.update(hands: [], speed: 1)
        let back = tracker.update(hands: [makeHand(palm: start, pinchRatio: pinched)], speed: 1)
        #expect(back.phase == .waitingForRelease)
    }

    @Test func lowConfidenceCountsAsLoss() {
        var tracker = engagedTracker()
        let unclear = tracker.update(hands: [makeHand(palm: start.offset(x: 0.05), pinchRatio: pinched, confidence: 0.1)], speed: 1)
        #expect(unclear.phase == .handUnclear)
        #expect(unclear.event == .lost)
        #expect(unclear.pointerDelta == .zero)
        let confident = tracker.update(hands: [makeHand(palm: start.offset(x: 0.05), pinchRatio: pinched)], speed: 1)
        #expect(confident.phase == .waitingForRelease)
        #expect(confident.pointerDelta == .zero)
    }

    @Test func degenerateGeometryIsRejected() {
        let config = PinchMotionConfig()
        #expect(HandMeasurement.measure(makeHand(palm: start, size: 0.01, pinchRatio: pinched), config: config) == nil)
        #expect(HandMeasurement.measure(makeHand(palm: start, size: 2, pinchRatio: pinched), config: config) == nil)
        #expect(HandMeasurement.measure(makeHand(palm: CGPoint(x: .nan, y: 0.5), pinchRatio: pinched), config: config) == nil)

        let collapsedJoint = HandJoint(location: start, confidence: 0.9)
        let collapsed = HandObservation(thumbTip: collapsedJoint, indexTip: collapsedJoint, wrist: collapsedJoint,
                                        indexKnuckle: collapsedJoint, middleKnuckle: collapsedJoint,
                                        littleKnuckle: collapsedJoint, chirality: .right)
        #expect(HandMeasurement.measure(collapsed, config: config) == nil)

        var tracker = PinchMotionTracker()
        #expect(tracker.update(hands: [collapsed], speed: 1).phase == .handUnclear)
    }

    @Test func pinchThresholdsScaleWithHandSize() {
        for size in [0.06, 0.2, 0.6] {
            let measured = HandMeasurement.measure(makeHand(palm: start, size: size, pinchRatio: 0.2), config: PinchMotionConfig())
            #expect(abs((measured?.pinchRatio ?? 0) - 0.2) < 0.0001)

            var tracker = PinchMotionTracker()
            _ = tracker.update(hands: [makeHand(palm: start, size: size, pinchRatio: open)], speed: 1)
            #expect(tracker.update(hands: [makeHand(palm: start, size: size, pinchRatio: 0.2)], speed: 1).event == .engaged)

            var notPinching = PinchMotionTracker()
            _ = notPinching.update(hands: [makeHand(palm: start, size: size, pinchRatio: open)], speed: 1)
            #expect(notPinching.update(hands: [makeHand(palm: start, size: size, pinchRatio: 0.5)], speed: 1).phase == .ready)
        }
    }

    @Test func motionIsMeasuredInHandSizes() {
        // Half a hand's length of motion moves the pointer the same distance near or far.
        for size in [0.06, 0.3] {
            var tracker = engagedTracker(size: size)
            let moved = tracker.update(hands: [makeHand(palm: start.offset(x: size / 2), size: size, pinchRatio: pinched)], speed: 1)
            #expect(abs(moved.pointerDelta.dx - 285) <= 1)
        }
    }

    @Test func stillHandWithSmallJitterNeverMoves() {
        var tracker = engagedTracker()
        var noise = SeededNoise(seed: 7)
        for _ in 0..<2000 {
            let palm = start.offset(x: noise.next() * 0.003, y: noise.next() * 0.003)
            #expect(tracker.update(hands: [makeHand(palm: palm, pinchRatio: pinched)], speed: 1).pointerDelta == .zero)
        }
    }

    @Test func largerJitterCannotAccumulateIntoDrift() {
        var tracker = engagedTracker()
        var noise = SeededNoise(seed: 42)
        var total = CGVector.zero
        for _ in 0..<2000 {
            let palm = start.offset(x: noise.next() * 0.008, y: noise.next() * 0.008)
            let delta = tracker.update(hands: [makeHand(palm: palm, pinchRatio: pinched)], speed: 1).pointerDelta
            total.dx += delta.dx
            total.dy += delta.dy
        }
        // Motion is measured between hand positions rather than integrated from velocity, and the
        // anchor stays within the jitter radius of the latest position, so the total is bounded
        // by (0.008 × √2 + 0.005) × 3000 ≈ 49 points however many frames pass.
        #expect(abs(total.dx) <= 50)
        #expect(abs(total.dy) <= 50)
    }

    @Test func slowMotionIsNotRoundedAway() {
        var tracker = engagedTracker()
        var total = 0.0
        // 0.0001 per frame is 0.3 points, below one whole point each frame.
        for step in 1...1000 {
            total += tracker.update(hands: [makeHand(palm: start.offset(x: Double(step) * 0.0001), pinchRatio: pinched)], speed: 1).pointerDelta.dx
        }
        #expect(abs(total - 285) <= 1)
    }

    @Test func jumpToAnotherPlaceCountsAsLoss() {
        var tracker = engagedTracker()
        let jumped = tracker.update(hands: [makeHand(palm: start.offset(x: 0.3), pinchRatio: pinched)], speed: 1)
        #expect(jumped.event == .lost)
        #expect(jumped.phase == .waitingForRelease)
        #expect(jumped.pointerDelta == .zero)
    }

    @Test func switchingHandsCountsAsLoss() {
        var tracker = engagedTracker()
        let switched = tracker.update(hands: [makeHand(palm: start, pinchRatio: pinched, chirality: .left)], speed: 1)
        #expect(switched.event == .lost)
        #expect(switched.pointerDelta == .zero)
    }

    @Test func followsHandNearestToPreviousPosition() {
        var tracker = engagedTracker()
        let otherBiggerHand = makeHand(palm: CGPoint(x: 0.4, y: 0.5), size: 0.25, pinchRatio: pinched, chirality: .left)
        let sameHand = makeHand(palm: start.offset(x: 0.01), pinchRatio: pinched)
        let update = tracker.update(hands: [otherBiggerHand, sameHand], speed: 1)
        #expect(update.phase == .pinching)
        #expect(update.event == nil)
        #expect(abs(update.pointerDelta.dx - 15) <= 1)
    }

    @Test func resetRequiresRelease() {
        var tracker = engagedTracker()
        tracker.reset()
        let afterReset = tracker.update(hands: [makeHand(palm: start.offset(x: 0.05), pinchRatio: pinched)], speed: 1)
        #expect(afterReset.phase == .waitingForRelease)
        #expect(afterReset.pointerDelta == .zero)
    }

    @Test func speedScalesPointerMotion() {
        var tracker = engagedTracker()
        let fast = tracker.update(hands: [makeHand(palm: start.offset(x: 0.1), pinchRatio: pinched)], speed: 2)
        #expect(abs(fast.pointerDelta.dx - 570) <= 1)
    }
}

struct HandJointTests {
    @Test func visionPointsAreMirroredForThePreview() {
        let aspect = 16.0 / 9.0
        // The raw camera image is unmirrored: a hand moving to the user's right moves left in it.
        let before = HandJoint.fromVision(normalizedX: 0.6, normalizedY: 0.5, confidence: 1, frameAspectRatio: aspect)
        let after = HandJoint.fromVision(normalizedX: 0.4, normalizedY: 0.5, confidence: 1, frameAspectRatio: aspect)
        #expect(after.location.x > before.location.x)
    }

    @Test func visionPointsAreAspectCorrected() {
        let aspect = 16.0 / 9.0
        // The same physical distance is a smaller normalized x span than y span in a wide frame.
        let origin = HandJoint.fromVision(normalizedX: 0.5, normalizedY: 0.5, confidence: 1, frameAspectRatio: aspect)
        let across = HandJoint.fromVision(normalizedX: 0.5 + 0.1 / aspect, normalizedY: 0.5, confidence: 1, frameAspectRatio: aspect)
        let up = HandJoint.fromVision(normalizedX: 0.5, normalizedY: 0.6, confidence: 1, frameAspectRatio: aspect)
        #expect(abs(origin.location.distance(to: across.location) - origin.location.distance(to: up.location)) < 1e-9)
    }

    @Test func rawVisionMotionMapsToMatchingPointerDirection() {
        var tracker = PinchMotionTracker()
        _ = tracker.update(hands: [visionHand(rawPalmX: 0.5, rawPalmY: 0.5, pinchRatio: open)], speed: 1)
        _ = tracker.update(hands: [visionHand(rawPalmX: 0.5, rawPalmY: 0.5, pinchRatio: pinched)], speed: 1)
        let right = tracker.update(hands: [visionHand(rawPalmX: 0.45, rawPalmY: 0.5, pinchRatio: pinched)], speed: 1)
        #expect(right.pointerDelta.dx > 0)
        let up = tracker.update(hands: [visionHand(rawPalmX: 0.45, rawPalmY: 0.55, pinchRatio: pinched)], speed: 1)
        #expect(up.pointerDelta.dy < 0)
    }
}

private let start = CGPoint(x: 1.0, y: 0.5)
private let open = 0.8
private let pinched = 0.1
private let betweenThresholds = 0.38

/// Returns a tracker that has seen an open hand and then engaged a pinch at `start`. — Claude Opus 5.5
private func engagedTracker(size: Double = 0.2) -> PinchMotionTracker {
    var tracker = PinchMotionTracker()
    _ = tracker.update(hands: [makeHand(palm: start, size: size, pinchRatio: open)], speed: 1)
    let engaged = tracker.update(hands: [makeHand(palm: start, size: size, pinchRatio: pinched)], speed: 1)
    precondition(engaged.event == .engaged)
    return tracker
}

/// Builds a view-space hand whose palm centre is `palm`, whose palm length is `size` and whose
/// thumb-to-index distance is `pinchRatio` palm lengths. — Claude Opus 5.5
private func makeHand(palm: CGPoint, size: Double = 0.2, pinchRatio: Double, confidence: Double = 0.9,
                      chirality: HandChirality = .right) -> HandObservation {
    func joint(_ x: Double, _ y: Double) -> HandJoint {
        HandJoint(location: CGPoint(x: x, y: y), confidence: confidence)
    }
    let tips = CGPoint(x: palm.x + 0.5 * size, y: palm.y + 0.7 * size)
    let halfGap = pinchRatio * size / 2
    // Wrist to middle knuckle is exactly `size`; the four palm joints average to `palm`.
    return HandObservation(thumbTip: joint(tips.x, tips.y - halfGap),
                           indexTip: joint(tips.x, tips.y + halfGap),
                           wrist: joint(palm.x, palm.y - 0.75 * size),
                           indexKnuckle: joint(palm.x - 0.3 * size, palm.y + 0.25 * size),
                           middleKnuckle: joint(palm.x, palm.y + 0.25 * size),
                           littleKnuckle: joint(palm.x + 0.3 * size, palm.y + 0.25 * size),
                           chirality: chirality)
}

/// Builds a hand from raw Vision coordinates, as the app does, in a 16:9 frame. — Claude Opus 5.5
private func visionHand(rawPalmX: Double, rawPalmY: Double, pinchRatio: Double) -> HandObservation {
    let aspect = 16.0 / 9.0
    let size = 0.2
    func joint(_ dx: Double, _ dy: Double) -> HandJoint {
        .fromVision(normalizedX: rawPalmX + dx / aspect, normalizedY: rawPalmY + dy, confidence: 0.9, frameAspectRatio: aspect)
    }
    let halfGap = pinchRatio * size / 2
    return HandObservation(thumbTip: joint(-0.5 * size, 0.7 * size - halfGap),
                           indexTip: joint(-0.5 * size, 0.7 * size + halfGap),
                           wrist: joint(0, -0.75 * size),
                           indexKnuckle: joint(0.3 * size, 0.25 * size),
                           middleKnuckle: joint(0, 0.25 * size),
                           littleKnuckle: joint(-0.3 * size, 0.25 * size),
                           chirality: .right)
}

/// Deterministic noise in -1...1 so jitter tests are repeatable. — Claude Opus 5.5
private struct SeededNoise {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(UInt64(1) << 53) * 2 - 1
    }
}

private extension CGPoint {
    func offset(x dx: Double = 0, y dy: Double = 0) -> CGPoint {
        CGPoint(x: x + dx, y: y + dy)
    }
}
