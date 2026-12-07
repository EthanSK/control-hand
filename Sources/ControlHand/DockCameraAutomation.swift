import AppKit
import CoreGraphics

struct DockDisplay: Identifiable, Equatable {
    let id: String
    let name: String

    @MainActor static func connected() -> [DockDisplay]? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success, count > 0 else { return nil }
        let screens = NSScreen.screens
        return ids.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 }.compactMap { id in
            guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
            let stableID = CFUUIDCreateString(nil, uuid) as String
            let name = screens.first {
                ($0.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value == id
            }?.localizedName ?? "Display \(stableID.suffix(6))"
            return DockDisplay(id: stableID, name: name)
        }.sorted {
            if $0.name == $1.name { return $0.id < $1.id }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

enum DockTrigger {
    static let off = "off"
    static let anyDisplay = "anyExternalDisplay"

    static func matches(_ trigger: String, displays: [DockDisplay]?) -> Bool? {
        if trigger == off { return false }
        guard let displays else { return nil }
        if trigger == anyDisplay { return !displays.isEmpty }
        return displays.contains { $0.id == trigger }
    }
}

struct DockCameraPreferences {
    var defaults: UserDefaults

    var trigger: String {
        get { defaults.string(forKey: "dockCameraTrigger") ?? DockTrigger.off }
        nonmutating set { defaults.set(newValue, forKey: "dockCameraTrigger") }
    }

    var displayName: String? {
        get { defaults.string(forKey: "dockCameraDisplayName") }
        nonmutating set { defaults.set(newValue, forKey: "dockCameraDisplayName") }
    }

    var isPaused: Bool {
        get { defaults.bool(forKey: "dockCameraPausedUntilDisconnect") }
        nonmutating set { defaults.set(newValue, forKey: "dockCameraPausedUntilDisconnect") }
    }
}

/// Ethan's “activate it when I dock in” follows a display connection and the selected camera.
/// Duplicate system events leave the current run alone. A deliberate Stop survives relaunch.
struct DockCameraAutomation {
    enum Action: Equatable { case start, stop }

    var isPaused: Bool
    private(set) var hasAttemptedStart = false

    mutating func update(isDocked: Bool?, isSessionAvailable: Bool, isCameraRunning: Bool,
                         isDockCamera: Bool, isCameraReady: Bool) -> Action? {
        guard isSessionAvailable, let isDocked else { return nil }
        guard isDocked else {
            self = DockCameraAutomation(isPaused: false)
            return isDockCamera ? .stop : nil
        }
        if isCameraRunning { hasAttemptedStart = true }
        guard !isPaused, !hasAttemptedStart, isCameraReady else { return nil }
        hasAttemptedStart = true
        return .start
    }

    mutating func cameraDisconnected() {
        hasAttemptedStart = false
    }
}
