import ControlHandCore

/// Each target keeps its own last visible twist. The volume gesture still
/// authorizes one hand at a time, and starts a fresh twist at zero. — GPT-6.2 Sol
struct VolumeDialPositions {
    private var video = 0.0
    private var spotify = 0.0

    subscript(target: VolumeTarget) -> Double {
        target == .video ? video : spotify
    }

    mutating func update(_ rotation: Double, for target: VolumeTarget) {
        switch target {
        case .video: video = rotation
        case .spotify: spotify = rotation
        }
    }
}

enum VolumeDialPhase: Equatable {
    case idle, detected, checking, engaged, unavailable

    init(target: VolumeTarget, status: VolumeHandStatus, isEnabled: Bool, result: VolumeOutputResult?) {
        guard isEnabled else { self = .unavailable; return }
        switch result {
        case .unavailable, .noVideo, .ambiguousVideo, .unsupported, .spotifyClosed, .spotifyPermission:
            self = .unavailable
            return
        case .level, .unconfirmed, .cancelled, nil:
            break
        }
        guard status.target == target else { self = .idle; return }
        switch status {
        case .detected: self = .detected
        case .checking: self = .checking
        case .engaged: self = .engaged
        default: self = .idle
        }
    }

    var label: String {
        switch self {
        case .idle: return "Idle"
        case .detected: return "Palm detected"
        case .checking: return "Checking"
        case .engaged: return "Engaged"
        case .unavailable: return "Unavailable"
        }
    }
}
