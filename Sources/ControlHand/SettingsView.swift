import AppKit
import SwiftUI

/// The one Settings window: Launch at Login, automatic docking with its simulator, the app's
/// version, website and update check, and the diagnostic log. Live camera status and the
/// gesture controls stay in the main window. — Claude Opus 5.5
struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section("General") {
                Toggle("Launch at Login", isOn: Binding(get: { model.launchAtLogin.isRequested },
                                                       set: model.launchAtLogin.setRequested))
                    .accessibilityLabel("Launch at Login")
                    .accessibilityIdentifier("launchAtLogin")
                if model.launchAtLogin.needsApproval {
                    Button("Approve in Login Items") { model.launchAtLogin.openLoginItems() }
                }
                if let error = model.launchAtLogin.errorMessage {
                    Text(error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                Toggle("Hand detection sound", isOn: $model.playsHandDetectionSound)
                    .accessibilityLabel("Hand detection sound")
                    .accessibilityIdentifier("handDetectionSound")
            }

            Section("Docking") {
                DockCameraSettings(model: model)
            }

            Section("About") {
                LabeledContent {
                    if model.updater.isConfigured {
                        Button("Check for Updates…") { model.updater.checkForUpdates() }
                    }
                } label: {
                    Text(AppInfo.name)
                    if let version = AppInfo.version { Text(version) }
                }
                Link("Website", destination: AppInfo.website)
            }

            // Troubleshooting history, not live status, so it lives here rather than in the
            // main window. Settings can stay open beside the preview while testing gestures.
            Section {
                DisclosureGroup("Log") {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(model.log.reversed()) { entry in
                                Text("\(entry.time.formatted(date: .omitted, time: .standard))  \(entry.message)")
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 120)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .windowMinimizeBehavior(.disabled)
        .onAppear { model.launchAtLogin.refresh() }
    }
}

let settingsWindowID = "settings"

extension OpenWindowAction {
    /// Brings the single Settings window forward, reusing it if it is already open. Activating
    /// matters when it is opened from the menu bar while another app is in front. — Claude Opus 5.5
    @MainActor func showSettings() {
        callAsFunction(id: settingsWindowID)
        NSApp.activate()
    }
}

/// Name and version come from the bundle, so the window title and Settings always show the
/// installed build. — Claude Opus 5.5
enum AppInfo {
    static var name: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Control Hand"
    }

    static var shortVersion: String? { infoString("CFBundleShortVersionString") }

    /// “Version 0.8.0 (15)”, or nil when running outside an app bundle.
    static var version: String? {
        guard let short = shortVersion else { return nil }
        guard let build = infoString("CFBundleVersion"), build != short else { return "Version \(short)" }
        return "Version \(short) (\(build))"
    }

    static let website = URL(string: "https://ethansk.github.io/control-hand/")!

    private static func infoString(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String, !value.isEmpty else { return nil }
        return value
    }
}
