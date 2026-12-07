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
        .defaultSize(width: 640, height: 690)
        .windowResizability(.contentMinSize)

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

/// Menu bar menu: status, Move and click, Start/Stop camera, the window and Quit. — Claude Opus 5.5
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
    let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Control Hand"
    guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
          !version.isEmpty else { return name }
    return "\(name) \(version)"
}
