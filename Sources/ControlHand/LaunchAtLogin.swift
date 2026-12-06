import Observation
import ServiceManagement

/// The system login item owns the preference and can be changed in System Settings.
@MainActor
@Observable
final class LaunchAtLogin {
    private var status: SMAppService.Status = .notRegistered
    private(set) var errorMessage: String?

    var isRequested: Bool { status == .enabled || status == .requiresApproval }
    var needsApproval: Bool { status == .requiresApproval }

    func refresh() {
        status = SMAppService.mainApp.status
    }

    func setRequested(_ requested: Bool) {
        refresh()
        guard requested != isRequested else { return }
        errorMessage = nil
        do {
            if requested {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        refresh()
    }

    func openLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
