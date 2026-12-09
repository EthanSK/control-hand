import Foundation

/// Ethan's “low-rate scanning” checks for hands five times a second, then follows every
/// available frame while any hand is visible. Keep brief losses fast so an occlusion does
/// not add a new acquisition pause. Admission also bounds Vision to one frame in flight.
/// All calls are made under the pipeline's scan lock. — GPT-6.1 Sol
struct HandScanScheduler {
    private var generation = -1
    private var epoch = -1
    private var hasInFlightFrame = false
    private var lastScanAt: TimeInterval?
    private var lastHandAt: TimeInterval?

    mutating func begin(at time: TimeInterval, generation: Int, epoch: Int) -> Bool {
        guard time.isFinite, !hasInFlightFrame else { return false }
        if self.generation != generation || self.epoch != epoch {
            self.generation = generation
            self.epoch = epoch
            lastScanAt = nil
            lastHandAt = nil
        }
        if !hasRecentHand(at: time), let lastScanAt, time - lastScanAt < Self.idleInterval { return false }
        lastScanAt = time
        hasInFlightFrame = true
        return true
    }

    /// The admitted frame uses background priority only when the existing scan policy has no
    /// recent hand. Partial hands, brief losses and Vision errors retain fast tracking. This
    /// changes scheduling priority, not scan cadence or gesture thresholds. — GPT-6.1 Sol
    var processingQoS: DispatchQoS.QoSClass {
        guard let lastScanAt, hasRecentHand(at: lastScanAt) else { return .background }
        return .userInteractive
    }

    mutating func finish(at time: TimeInterval, hasHand: Bool, hasVisionError: Bool) {
        // A failed request cannot establish that the hand left. Retry at tracking speed.
        if hasHand || hasVisionError { lastHandAt = time }
        hasInFlightFrame = false
    }

    private func hasRecentHand(at time: TimeInterval) -> Bool {
        lastHandAt.map { time - $0 < Self.briefLossInterval } ?? false
    }

    private static let idleInterval: TimeInterval = 0.20
    private static let briefLossInterval: TimeInterval = 0.40
}
