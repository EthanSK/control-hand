import SwiftUI

struct DockCameraSettings: View {
    @Bindable var model: AppModel
    @State private var simulation = DockCameraSimulation()
    @State private var outcome: DockCameraSimulation.Outcome?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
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

            Toggle("Stop camera when undocked", isOn: Binding(get: { model.stopsCameraWhenUndocked },
                                                              set: model.setStopsCameraWhenUndocked))

            DisclosureGroup("Test docking") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Uses your dock settings with a simulated display and camera.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Simulate docking") { simulate(isDocked: true) }
                        Button("Simulate undocking") { simulate(isDocked: false) }
                    }
                    if let outcome { Text(outcome.message) }
                }
                .padding(.top, 6)
            }
        }
    }

    private func simulate(isDocked: Bool) {
        outcome = simulation.send(isDocked: isDocked, trigger: model.dockTrigger,
                                  stopsWhenUndocked: model.stopsCameraWhenUndocked)
    }
}
