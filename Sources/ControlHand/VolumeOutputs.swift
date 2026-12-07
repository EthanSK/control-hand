import AppKit
import Carbon
import ControlHandCore
import Foundation

enum VolumeOutputResult: Equatable {
    case level(Int)
    case unavailable
    case noVideo
    case ambiguousVideo
    case unsupported
    case spotifyClosed
    case spotifyPermission
    case unconfirmed
    case cancelled
}

@MainActor
final class VolumeOutputs {
    private let video = VideoVolumeBridge()
    private let spotifyQueue = DispatchQueue(label: "control-hand.spotify", qos: .userInitiated)
    private var inFlight: Set<Output> = []

    /// Returns false when the step is dropped up front (stale gesture or a request for that
    /// output still in flight), so the floating knobs only show steps that were sent. — Claude Opus 5.5
    @discardableResult
    func adjust(_ target: VolumeTarget, by delta: Int, isCurrent: @escaping @Sendable () -> Bool,
                completion: @escaping @MainActor (VolumeOutputResult) -> Void) -> Bool {
        let output: Output = target == .video ? .video : .spotify
        guard isCurrent(), inFlight.insert(output).inserted else { return false }
        let finish: @MainActor (VolumeOutputResult) -> Void = { [weak self] result in
            self?.inFlight.remove(output)
            completion(result)
        }
        switch output {
        case .video:
            video.adjust(by: delta, isCurrent: isCurrent, completion: finish)
        case .spotify:
            spotifyQueue.async {
                let result = SpotifyVolume.adjust(by: delta, isCurrent: isCurrent)
                DispatchQueue.main.async { finish(result) }
            }
        }
        return true
    }

    func requestSpotifyPermission(completion: @escaping @MainActor (Bool) -> Void) {
        spotifyQueue.async {
            let allowed = SpotifyVolume.authorize(ask: true)
            DispatchQueue.main.async { completion(allowed) }
        }
    }

    private enum Output { case video, spotify }
}

@MainActor
final class VideoVolumeBridge: NSObject {
    private let center = DistributedNotificationCenter.default()
    private var pending: (id: String, action: String, finish: ([AnyHashable: Any]?) -> Void)?

    override init() {
        super.init()
        center.addObserver(self, selector: #selector(received(_:)), name: Self.reply, object: nil,
                           suspensionBehavior: .deliverImmediately)
    }

    deinit { center.removeObserver(self) }

    @objc private nonisolated func received(_ note: Notification) {
        Task { @MainActor [weak self] in self?.receive(note.userInfo) }
    }

    func adjust(by delta: Int, isCurrent: @escaping () -> Bool, completion: @escaping (VolumeOutputResult) -> Void) {
        send(action: "status", timeout: 0.65) { [weak self] status in
            guard let self, isCurrent() else { completion(.cancelled); return }
            guard status?["state"] as? String == "available", status?["protocolVersion"] as? Int == 1 else {
                completion(.unavailable); return
            }
            let capabilities = Set(status?["capabilities"] as? [String] ?? [])
            guard capabilities.isSuperset(of: ["youtubeAbsoluteVolume", "youtubeRelativeVolume", "relayYouTubeRelativeVolume"]) else {
                completion(.unsupported); return
            }
            self.send(action: "adjustVolume", delta: delta, timeout: 2.55) { reply in
                completion(Self.outcome(reply, delta: delta))
            }
        }
    }

    private func send(action: String, delta: Int? = nil, timeout: TimeInterval,
                      completion: @escaping ([AnyHashable: Any]?) -> Void) {
        let id = UUID().uuidString
        pending = (id, action, completion)
        var fields: [String: Any] = ["requestId": id, "action": action, "issuedAt": Int(Date().timeIntervalSince1970 * 1000)]
        if let delta { fields["volumeDeltaPercent"] = delta }
        center.postNotificationName(Self.request, object: nil, userInfo: fields, deliverImmediately: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard self?.pending?.id == id else { return }
            self?.pending = nil
            completion(nil)
        }
    }

    private func receive(_ fields: [AnyHashable: Any]?) {
        guard let fields, let pending, fields["requestId"] as? String == pending.id,
              fields["action"] as? String == pending.action else { return }
        self.pending = nil
        pending.finish(fields)
    }

    static func outcome(_ fields: [AnyHashable: Any]?, delta: Int) -> VolumeOutputResult {
        guard let fields, fields["protocolVersion"] as? Int == 1, fields["state"] as? String == "done" else {
            return .unconfirmed
        }
        if fields["confirmed"] as? Bool != true, fields["changed"] as? Bool != true {
            switch fields["reason"] as? String {
            case "no-youtube-target": return .noVideo
            case "ambiguous-youtube-target": return .ambiguousVideo
            case "volume-unsupported": return .unsupported
            default: return .unconfirmed
            }
        }
        guard fields["confirmed"] as? Bool == true,
              let before = fields["previousVolumePercent"] as? Int, (0...100).contains(before),
              let after = fields["volumePercent"] as? Int, after == VolumeTarget.level(before, adjustedBy: delta),
              let paused = fields["paused"] as? Bool, let playing = fields["playing"] as? Bool, paused != playing,
              fields["muted"] as? Bool != nil else { return .unconfirmed }
        return .level(after)
    }

    // Agent Flow Bridge's existing H Chat video wire protocol. Keep both names and
    // fields interoperable with AgentFlowBridgeShared.swift. — GPT-6.2 Sol
    private static let request = Notification.Name("com.ethansk.hellochat.video.request")
    private static let reply = Notification.Name("com.ethansk.hellochat.video.reply")
}

enum SpotifyVolume {
    static func adjust(by delta: Int, isCurrent: () -> Bool) -> VolumeOutputResult {
        guard let pid = processID else { return .spotifyClosed }
        guard authorize(pid: pid, ask: false) else { return .spotifyPermission }
        return adjust(by: delta, isCurrent: { isCurrent() && processID == pid },
            read: { try read(pid) }, write: { _ = try send(pid, operation: AEEventID(kAESetData), volume: $0) })
    }

    static func adjust(by delta: Int, isCurrent: () -> Bool,
                       read: () throws -> Int, write: (Int) throws -> Void) -> VolumeOutputResult {
        do {
            guard isCurrent() else { return .cancelled }
            let before = try read()
            let next = VolumeTarget.level(before, adjustedBy: delta)
            guard next != before else { return .level(before) }
            guard try read() == before, isCurrent() else { return .cancelled }
            try write(next)
            let actual = try read()
            // Spotify's native integer readback can be one point below the request.
            // Keep the readback without submitting a second write. — GPT-6.2 Sol
            return (actual == next || actual == next - 1) ? .level(actual) : .unconfirmed
        } catch {
            return .unconfirmed
        }
    }

    static func authorize(pid: pid_t? = nil, ask: Bool) -> Bool {
        guard let pid = pid ?? processID else { return false }
        return AEDeterminePermissionToAutomateTarget(NSAppleEventDescriptor(processIdentifier: pid).aeDesc,
            AEEventClass(kAECoreSuite), typeWildCard, ask) == noErr
    }

    private static var processID: pid_t? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").filter { !$0.isTerminated }
        return apps.count == 1 ? apps.first?.processIdentifier : nil
    }

    private static func read(_ pid: pid_t) throws -> Int {
        let reply = try send(pid, operation: AEEventID(kAEGetData))
        guard let value = reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)),
              value.descriptorType == typeSInt32, (0...100).contains(value.int32Value) else { throw BadReply() }
        return Int(value.int32Value)
    }

    // Use the same Spotify sound-volume property as H Chat. Address the running
    // process directly and write only that property. — GPT-6.2 Sol
    private static func send(_ pid: pid_t, operation: AEEventID, volume: Int? = nil) throws -> NSAppleEventDescriptor {
        let property = NSAppleEventDescriptor.record()
        property.setDescriptor(.init(typeCode: OSType(typeProperty)), forKeyword: AEKeyword(keyAEDesiredClass))
        property.setDescriptor(.init(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
        property.setDescriptor(.init(typeCode: 0x70566f6c), forKeyword: AEKeyword(keyAEKeyData))
        property.setDescriptor(.null(), forKeyword: AEKeyword(keyAEContainer))
        guard let object = property.coerce(toDescriptorType: OSType(typeObjectSpecifier)) else { throw BadReply() }
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kAECoreSuite), eventID: operation,
            targetDescriptor: .init(processIdentifier: pid), returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(object, forKeyword: AEKeyword(keyDirectObject))
        if let volume { event.setParam(.init(int32: Int32(volume)), forKeyword: AEKeyword(keyAEData)) }
        let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 0.5)
        guard reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value ?? 0 == 0 else { throw BadReply() }
        return reply
    }

    private struct BadReply: Error {}
}
