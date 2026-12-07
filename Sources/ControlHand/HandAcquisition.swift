import Foundation

struct HandDetectionSoundPreference {
    let defaults: UserDefaults

    var isEnabled: Bool {
        defaults.bool(forKey: Self.key)
    }

    func save(_ isEnabled: Bool) {
        defaults.set(isEnabled, forKey: Self.key)
    }

    private static let key = "playsHandDetectionSound"
}

/// Debounces Ethan's “starts detecting my hand” sound independently of gesture engagement.
struct HandAcquisition {
    private var hasHand = false
    private var transitionStartedAt: TimeInterval?
    private var lastFrameAt: TimeInterval?

    /// Returns true once for each stable acquisition. A short loss does not rearm the cue.
    mutating func update(isHandVisible: Bool, at time: TimeInterval) -> Bool {
        guard time.isFinite, lastFrameAt.map({ time > $0 }) ?? true else { return false }
        if let lastFrameAt, time - lastFrameAt > 0.25 {
            transitionStartedAt = nil
        }
        lastFrameAt = time

        guard isHandVisible != hasHand else {
            transitionStartedAt = nil
            return false
        }
        guard let start = transitionStartedAt else {
            transitionStartedAt = time
            return false
        }
        let debounce = isHandVisible ? 0.18 : 0.40
        guard time - start >= debounce else { return false }
        hasHand = isHandVisible
        transitionStartedAt = nil
        return hasHand
    }
}
