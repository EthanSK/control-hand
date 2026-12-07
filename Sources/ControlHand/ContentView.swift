import ControlHandCore
import SwiftUI

/// The main window: preview, status, camera controls, Move and click, speed and the log. — Claude Opus 5.5
struct ContentView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                Color.black
                if !model.hasLiveCamera {
                    Text(model.statusText)
                        .foregroundStyle(.white.opacity(0.72))
                } else {
                    CameraPreview(frame: model.previewFrame, overlay: model.overlay, volumeOverlay: model.showsHandOutline ? model.volumeOverlay : nil,
                                  isMirrored: model.isPreviewMirrored)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .frame(maxWidth: .infinity)

            if model.hasLiveCamera {
                Text(model.statusText)
                    .font(.headline)
            }

            HStack {
                Picker("Camera", selection: Binding(get: { model.selectedCameraID }, set: model.selectCamera)) {
                    if model.selectedCameraID == nil {
                        Text("Choose a camera").tag(nil as String?)
                    }
                    if let id = model.selectedCameraID, !model.cameras.contains(where: { $0.id == id }) {
                        Text(model.selectedCameraName ?? "Unavailable camera").tag(Optional(id))
                    }
                    ForEach(model.cameras) { camera in
                        let hasSameName = model.cameras.contains { $0.name == camera.name && $0.id != camera.id }
                        let title = hasSameName ? "\(camera.name) (\(camera.id.suffix(6)))" : camera.name
                        Text(title).tag(Optional(camera.id)).disabled(!camera.isAvailable)
                    }
                }
                .disabled(model.cameraState != .off || model.cameras.isEmpty)
                .pickerStyle(.menu)
                CameraButton(model: model)
                Spacer()
                Toggle("Mirror preview", isOn: $model.isPreviewMirrored)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Toggle("Volume controls", isOn: Binding(get: { model.isVolumeEnabled },
                                                             set: { model.setVolumeEnabled($0) }))
                        .disabled(!model.hasLiveCamera)
                    Spacer()
                    Toggle("Draw hand outline", isOn: $model.showsHandOutline)
                }
                Text("Spread your fingers with your palm facing the camera. Twist right to raise volume, left to lower it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    volumeCard(for: .video)
                    volumeCard(for: .spotify)
                }
                .fixedSize(horizontal: false, vertical: true)
                if model.spotifyResult == .spotifyPermission {
                    Button("Allow Spotify control") { model.allowSpotifyControl() }
                }
            }

            if model.features.pointerControlsAvailable {
                DisclosureGroup("Pointer controls") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Move and click", isOn: Binding(get: { model.isPointerEnabled },
                                                               set: { model.setPointerEnabled($0) }))
                            .disabled(!model.hasLiveCamera)
                        Text("Pinch and move to aim, then hold still to click. Release before you pause to move without clicking.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        HStack {
                            Text("Speed")
                            Slider(value: $model.speed, in: 0.25...3)
                            Text("\(model.speed, format: .number.precision(.fractionLength(1)))×")
                                .monospacedDigit()
                                .frame(width: 40, alignment: .trailing)
                        }
                    }
                    .padding(.top, 6)
                }
            }

            if let notice = model.notice ?? model.cameraHelp {
                Text(notice)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Picker("Start camera when docked", selection: Binding(get: { model.dockTrigger }, set: model.setDockTrigger)) {
                Text("Off").tag(DockTrigger.off)
                Text("Any external display").tag(DockTrigger.anyDisplay)
                if let name = model.dockDisplayName, !model.dockDisplays.contains(where: { $0.id == model.dockTrigger }) {
                    Text("\(name) (disconnected)").tag(model.dockTrigger)
                }
                ForEach(model.dockDisplays) { display in
                    let hasSameName = model.dockDisplays.contains { $0.name == display.name && $0.id != display.id }
                    Text(hasSameName ? "\(display.name) (\(display.id.suffix(6)))" : display.name).tag(display.id)
                }
            }
            .pickerStyle(.menu)

            Toggle("Launch at Login", isOn: Binding(get: { model.launchAtLogin.isRequested },
                                                   set: model.launchAtLogin.setRequested))
            if model.launchAtLogin.needsApproval {
                Button("Approve in Login Items") { model.launchAtLogin.openLoginItems() }
            }
            if let error = model.launchAtLogin.errorMessage {
                Text(error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }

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
        .padding(16)
        .frame(minWidth: 520)
    }
    private func volumeCard(for target: VolumeTarget) -> some View {
        let (title, hand, result) = target == .video
            ? ("YouTube (Agent Flow Bridge)", "Left hand", model.videoResult)
            : ("Spotify", "Right hand", model.spotifyResult)
        let phase = VolumeDialPhase(target: target, status: model.volumeStatus,
                                    isEnabled: model.hasLiveCamera && model.isVolumeEnabled, result: result)

        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 3) {
                Text(hand).font(.caption).foregroundStyle(.secondary)
                Text(title).font(.headline)
                Text(phase.label)
                    .font(.caption)
                    .foregroundStyle(phase == .engaged ? Color.green : .secondary)
                Text(result?.label ?? "—")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            RotationKnob(title: title, radians: model.dialPositions[target], phase: phase)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
    }

}

struct RotationKnob: View {
    let title: String
    let radians: Double
    let phase: VolumeDialPhase

    private var isEngaged: Bool { phase == .engaged }

    private var rotationLabel: String {
        let degrees = Int((radians * 180 / .pi).rounded())
        if degrees == 0 { return "0°" }
        return degrees > 0 ? "\(degrees)° right" : "\(-degrees)° left"
    }

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                ForEach(0..<12) { tick in
                    Capsule()
                        .fill(Color.secondary.opacity(tick == 0 ? 0.85 : 0.36))
                        .frame(width: tick == 0 ? 2 : 1.5, height: 4)
                        .offset(y: -25)
                        .rotationEffect(.degrees(Double(tick) * 30))
                }
                Circle()
                    .fill(.quaternary)
                    .overlay { Circle().strokeBorder(isEngaged ? Color.green : .secondary.opacity(0.5), lineWidth: 1) }
                    .frame(width: 40, height: 40)
                Capsule()
                    .fill(isEngaged ? Color.green : .secondary)
                    .frame(width: 3, height: 9)
                    .offset(y: -12)
                    .rotationEffect(.radians(radians))
            }
            .frame(width: 56, height: 56)
            Text(rotationLabel)
                .font(.caption.monospacedDigit())
                .foregroundStyle(isEngaged ? Color.primary : .secondary)
                .lineLimit(1)
        }
        .frame(width: 76)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) hand rotation")
        .accessibilityValue("\(rotationLabel), \(phase.label)")
    }
}

/// Start camera / Stop camera, shared by the window and the menu bar. — Claude Opus 5.5
struct CameraButton: View {
    let model: AppModel

    var body: some View {
        if model.cameraState == .off {
            Button("Start camera") { model.startCamera() }
                .disabled(!model.hasSelectedCamera)
        } else {
            Button("Stop camera") { model.stopCamera(reason: .userRequested) }
        }
    }
}

extension VolumeOutputResult {
    var label: String {
        switch self {
        case .level(let value): return "\(value)%"
        case .unavailable: return "Agent Flow Bridge unavailable"
        case .noVideo: return "No YouTube video found"
        case .ambiguousVideo: return "More than one YouTube video found"
        case .unsupported: return "YouTube volume control unavailable"
        case .spotifyClosed: return "Open Spotify to adjust volume"
        case .spotifyPermission: return "Spotify permission needed"
        case .unconfirmed: return "Volume change unconfirmed"
        case .cancelled: return "—"
        }
    }
}
