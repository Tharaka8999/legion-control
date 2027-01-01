import SwiftUI

/// The quick controls under the menu bar icon. Everything else is in the main window.
struct PanelView: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject var tools: ToolsModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Legion 34W-2c").font(.headline)
            if model.loading {
                ProgressView("Reading monitor settings…").controlSize(.small)
            } else if !model.connected {
                Text("Monitor not found. Check that it is on and connected.").foregroundStyle(.secondary)
                Button("Try again") { Task { await model.refresh() } }
            } else {
                if let hdr = model.hdrOn {
                    Toggle("HDR", isOn: Binding(get: { hdr }, set: { model.setHDR($0) }))
                        .toggleStyle(.switch).disabled(model.switchingHDR)
                }
                SliderRow(model: model, code: .brightness)
                SliderRow(model: model, code: .contrast)
                if let split = model.values[.pictureSplit], split != 0 || model.applying {
                    Button("Turn split screen off") { model.setPictureSplit(0) }.disabled(model.applying)
                } else {
                    Button("Two windows side by side") { tools.sideBySide() }
                }
                if !tools.saved.profiles.isEmpty {
                    Menu("Apply profile") {
                        ForEach(tools.saved.profiles) { p in Button(p.name) { Task { await model.apply(p) } } }
                    }
                }
                if let message = model.message ?? tools.message {
                    Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider()
            HStack {
                Button("Open Legion Control") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .tint(Theme.accent)
        .padding(16).frame(width: 320)
        .onAppear { Task { await model.refresh() } }
    }
}
