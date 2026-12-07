import AppKit

@main
struct ControlHandLaunch {
    @MainActor static func main() {
        guard CommandLine.arguments.dropFirst() == ["--check-camera"] else {
            ControlHandApp.main()
            return
        }
        // Use the installed app's real camera path without opening a window,
        // prompting for permissions or enabling either input mode. — GPT-6.2 Sol
        let model = AppModel(automaticallyArmsVolume: false, allowsHandDetectionSound: false)
        let deadline = ProcessInfo.processInfo.systemUptime + 6
        model.startCamera(requestPermission: false)
        while model.cameraState != .off, !model.hasProcessedFrame, ProcessInfo.processInfo.systemUptime < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        let passed = model.hasProcessedFrame
        let name = model.selectedCameraName ?? "Camera"
        let resolution = model.firstUsableResolution ?? "unknown resolution"
        let status = passed ? "\(name): \(resolution) usable frame processed by Vision"
                            : model.notice ?? "\(name): \(model.statusText)"
        model.stopCamera(reason: .appQuitting)
        print(status)
        exit(passed ? EXIT_SUCCESS : EXIT_FAILURE)
    }
}
