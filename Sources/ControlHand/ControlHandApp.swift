import AppKit
import ControlHandCore
import SwiftUI

/// Control Hand controls YouTube or Spotify volume with an open-palm twist.
struct ControlHandApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window(controlHandTitle, id: mainWindowID) {
            ContentView(model: appDelegate.model)
        }
        .defaultSize(width: 640, height: 620)
        .windowResizability(.contentMinSize)
        .commands { SettingsCommands() }

        // One reusable window, sized to its content. It never opens by itself at launch or
        // login and isn't restored after quitting; the app menu item replaces its Window menu entry.
        Window("Settings", id: settingsWindowID) {
            SettingsView(model: appDelegate.model)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        MenuBarExtra {
            MenuBarContent(model: appDelegate.model)
        } label: {
            Image(systemName: appDelegate.model.isMovingPointer || appDelegate.model.volumeTarget != nil ? "hand.raised.fill" : "hand.raised")
        }
    }
}

/// Owns the model so quitting can stop the camera and pointer before the app exits. — Claude Opus 5.5
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.launchAtLogin.refresh()
        model.refreshDockDisplays()
        if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
           let handoff = CameraUpdateHandoff.consume(build: build, cameraID: model.selectedCameraID) {
            model.isPreviewMirrored = handoff.isPreviewMirrored
            let fromDock = handoff.isDockCamera == true
            if !fromDock || model.isDockConnected == true || !model.stopsCameraWhenUndocked {
                model.startCamera(requestPermission: false, armVolume: handoff.isVolumeEnabled, fromDock: fromDock)
            }
        }
        model.beginDockMonitoring()
        model.updater.start(model: model)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        model.refreshDockDisplays()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.launchAtLogin.refresh()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stopCamera(reason: .appQuitting)
    }
}

/// Control Hand > Settings… (⌘,) opens the same single Settings window. — Claude Opus 5.5
private struct SettingsCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { openWindow.showSettings() }
                .keyboardShortcut(",")
        }
    }
}

/// Menu bar menu: the window, status, Move and click, Start/Stop camera, Settings, updates and
/// Quit, so everything stays reachable with the main window closed. — Claude Opus 5.5
struct MenuBarContent: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(controlHandTitle) {
            openWindow(id: mainWindowID)
            NSApp.activate()
        }
        Divider()
        Text(model.statusText)
        Toggle("Volume controls", isOn: Binding(get: { model.isVolumeEnabled },
                                                 set: { model.setVolumeEnabled($0) }))
            .disabled(!model.hasLiveCamera)
        if model.features.pointerControlsAvailable {
            Divider()
            Toggle("Move and click", isOn: Binding(get: { model.isPointerEnabled },
                                                   set: { model.setPointerEnabled($0) }))
                .disabled(!model.hasLiveCamera)
        }
        CameraButton(model: model)
        Divider()
        Button("Settings…") { openWindow.showSettings() }
            .keyboardShortcut(",")
        if model.updater.isConfigured {
            Button("Check for Updates…") { model.updater.checkForUpdates() }
        }
        Button("Quit Control Hand") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

private let mainWindowID = "main"

private var controlHandTitle: String {
    guard let version = AppInfo.shortVersion else { return AppInfo.name }
    return "\(AppInfo.name) \(version)"
}
