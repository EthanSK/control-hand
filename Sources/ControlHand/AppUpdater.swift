import AppKit
import Observation
import Sparkle

@MainActor
@Observable
final class AppUpdater: NSObject, SPUUpdaterDelegate {
    private weak var model: AppModel?
    @ObservationIgnored private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
    @ObservationIgnored private var installingBuild: String?
    private(set) var isConfigured = false

    func start(model: AppModel) {
        guard !isConfigured, let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32 else { return }
        self.model = model
        isConfigured = true
        controller.startUpdater()
    }

    func checkForUpdates() {
        guard isConfigured else { return }
        controller.checkForUpdates(nil)
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        installingBuild = item.versionString
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        defer { installingBuild = nil }
        // Sparkle calls this only when it is about to relaunch the app.
        guard let build = installingBuild, let model, model.hasLiveCamera,
              let cameraID = model.selectedCameraID else { return }
        CameraUpdateHandoff(build: build, recordedAt: Date(), cameraID: cameraID,
                            isVolumeEnabled: model.isVolumeEnabled,
                            isPreviewMirrored: model.isPreviewMirrored, isDockCamera: model.isDockCamera).save()
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        installingBuild = nil
        CameraUpdateHandoff.clear()
    }
}

struct CameraUpdateHandoff: Codable {
    let build: String
    let recordedAt: Date
    let cameraID: String
    let isVolumeEnabled: Bool
    let isPreviewMirrored: Bool
    var isDockCamera: Bool? = nil

    func save(in defaults: UserDefaults = .standard) {
        defaults.set(try? PropertyListEncoder().encode(self), forKey: Self.key)
    }

    static func clear(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }

    static func consume(build: String, cameraID: String?, now: Date = Date(),
                        in defaults: UserDefaults = .standard) -> Self? {
        guard let encoded = defaults.data(forKey: key) else { return nil }
        clear(in: defaults)
        guard let record = try? PropertyListDecoder().decode(Self.self, from: encoded),
              record.build == build, record.cameraID == cameraID,
              (0...180).contains(now.timeIntervalSince(record.recordedAt)) else { return nil }
        return record
    }

    private static let key = "cameraUpdateHandoff"
}
