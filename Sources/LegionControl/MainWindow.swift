import SwiftUI

enum Theme {
    static let accent = Color(red: 0.506, green: 0.388, blue: 0.843)
    /// The accent for text, lighter in dark mode so it stays readable.
    static let accentText = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(red: 0.72, green: 0.64, blue: 0.97, alpha: 1) : NSColor(red: 0.506, green: 0.388, blue: 0.843, alpha: 1)
    })
    static let navy = Color(red: 0.067, green: 0.094, blue: 0.310)
    static let page = dynamic(0.957, 0.13)
    static let card = dynamic(1, 0.18)
    static let line = dynamic(0.86, 0.28)

    private static func dynamic(_ light: CGFloat, _ dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            NSColor(white: a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light, alpha: 1)
        })
    }
}

enum Tab: String, CaseIterable {
    case about = "About", basic = "Basic Settings", advanced = "Advanced Settings", more = "More"
}

@MainActor
final class Navigation: ObservableObject {
    @Published var tab = Tab.about
    @Published var confirmReset = false
}

struct MainWindow: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject var tools: ToolsModel
    @ObservedObject var nav: Navigation

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.line).frame(height: 1)
            if model.loading {
                ProgressView("Reading monitor settings…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !model.connected {
                VStack(spacing: 12) {
                    Text("Monitor not found").font(.title3.weight(.semibold))
                    Text("Check that it is on and connected.").foregroundStyle(.secondary)
                    Button("Try again") { Task { await model.refresh() } }.buttonStyle(PillButton(primary: true))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    page.padding(.horizontal, 36).padding(.vertical, 28).frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            if let text = tools.message ?? model.message {
                HStack {
                    Label(text, systemImage: "info.circle")
                    Spacer()
                    Button("Dismiss") { tools.message = nil; model.message = nil }.buttonStyle(.plain).foregroundStyle(Theme.accentText)
                }
                .padding(.horizontal, 36).padding(.vertical, 10).background(Theme.card)
            }
        }
        .background(Theme.page)
        .tint(Theme.accent)
        .frame(minWidth: 940, minHeight: 600)
        .onAppear { Task { await model.refresh() } }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Legion Control").font(.system(size: 20, weight: .semibold))
                Text("Legion 34W-2c").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            }
            .padding(.bottom, 14)
            Spacer()
            ForEach(Tab.allCases, id: \.self) { tab in
                Button { nav.tab = tab } label: {
                    VStack(spacing: 14) {
                        Text(tab.rawValue.uppercased()).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(nav.tab == tab ? Theme.accentText : .secondary)
                        Rectangle().fill(nav.tab == tab ? Theme.accent : .clear).frame(height: 3)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(nav.tab == tab ? .isSelected : [])
            }
        }
        .padding(.horizontal, 36).padding(.top, 32)
        .background(Theme.card)
    }

    @ViewBuilder private var page: some View {
        switch nav.tab {
        case .about: about
        case .basic: basic
        case .advanced: AdvancedPage(model: model, tools: tools)
        case .more: more
        }
    }

    // MARK: About

    private var about: some View {
        HStack(alignment: .top, spacing: 48) {
            VStack(alignment: .leading, spacing: 24) {
                MonitorPicture().frame(width: 270, height: 160)
                LazyVGrid(columns: [GridItem(.fixed(130), alignment: .leading), GridItem(.fixed(130), alignment: .leading)], alignment: .leading, spacing: 16) {
                    fact("Active Area Size", "34 inch")
                    fact("Native Resolution", "3440 x 1440")
                    fact("Refresh Rate", tools.currentMode.map { "\(Int($0.refreshRate.rounded())) Hz" })
                    fact("Firmware Version", model.firmware)
                    fact("Input", VCP.input.options.first { $0.value == model.values[.input] }?.name)
                    fact("Hours Used", model.hoursUsed.map(String.init))
                }
            }
            VStack(alignment: .leading, spacing: 28) {
                hdrNote
                SliderRow(model: model, code: .brightness)
                SliderRow(model: model, code: .contrast)
                SettingBlock(title: "Gaming Tools", symbol: "gamecontroller") {
                    HStack(spacing: 18) {
                        IconChoice(name: "Aim Point", symbol: "scope", selected: tools.aimOn) { tools.aimOn.toggle() }
                        IconChoice(name: "Timer", symbol: "timer", selected: tools.timerOn) { tools.timerOn.toggle() }
                        IconChoice(name: "Hardware", symbol: "gauge.with.dots.needle.50percent", selected: tools.hardwareOn) { tools.hardwareOn.toggle() }
                    }
                }
                ColourRow(model: model)
            }
            .frame(maxWidth: 520, alignment: .leading)
            Spacer(minLength: 0)
        }
    }

    private func fact(_ name: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.system(size: 12, weight: .semibold))
            Text(value ?? "Unknown").font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var hdrNote: some View {
        if model.hdrOn == true {
            HStack {
                Text("HDR is on, so the monitor locks brightness, contrast, game mode and dynamic contrast.")
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Turn HDR off") { model.setHDR(false) }.buttonStyle(PillButton()).disabled(model.switchingHDR)
            }
            .padding(12).background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    // MARK: Basic

    private var basic: some View {
        VStack(alignment: .leading, spacing: 28) {
            hdrNote
            HStack(alignment: .top, spacing: 48) {
                VStack(alignment: .leading, spacing: 28) {
                    SliderRow(model: model, code: .brightness)
                    SliderRow(model: model, code: .contrast)
                    ColourRow(model: model)
                    if model.values[.colourMode] == 0x0B {
                        SliderRow(model: model, code: .red)
                        SliderRow(model: model, code: .green)
                        SliderRow(model: model, code: .blue)
                    }
                    OptionRow(model: model, code: .gamma)
                    VideoSignal(model: model)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 28) {
                    if let hdr = model.hdrOn {
                        SettingBlock(title: "HDR", symbol: "sparkles.tv", detail: "The HDR switch in macOS. The screen goes blank for a moment.") {
                            Toggle("HDR", isOn: Binding(get: { hdr }, set: { model.setHDR($0) }))
                                .labelsHidden().toggleStyle(.switch).disabled(model.switchingHDR)
                        }
                    }
                    OptionRow(model: model, code: .hdrMode)
                    OptionRow(model: model, code: .gameMode)
                    OptionRow(model: model, code: .responseTime)
                    if let v = model.values[.dynamicContrast] {
                        SettingBlock(title: "Dynamic Contrast", symbol: VCP.dynamicContrast.symbol) {
                            Toggle("Dynamic Contrast", isOn: Binding(get: { v == 1 }, set: { model.set(.dynamicContrast, $0 ? 1 : 0) }))
                                .labelsHidden().toggleStyle(.switch).disabled(model.isLocked(.dynamicContrast))
                        }
                    }
                    OptionRow(model: model, code: .aspect)
                    resolution
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private var resolution: some View {
        if let mode = tools.currentMode {
            SettingBlock(title: "Resolution & Refresh Rate", symbol: "rectangle.dashed") {
                ResolutionPicker(tools: tools, mode: mode)
            }
        }
    }

    // MARK: More

    private var more: some View {
        VStack(alignment: .leading, spacing: 30) {
            SettingBlock(title: "Start-up", symbol: "power") {
                Toggle("Open Legion Control at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
            }
            SettingBlock(title: "Color Filters", symbol: "camera.filters", detail: "Make photos and colours easier to see with a macOS colour filter.") {
                Button("Open Display accessibility settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?Seeing_Display")!)
                }
                .buttonStyle(PillButton())
            }
            SettingBlock(title: "Factory Reset", symbol: "arrow.counterclockwise", detail: "Resets every setting stored in the monitor. This can't be undone; save a profile first to keep your picture settings.") {
                if nav.confirmReset {
                    HStack {
                        Button("Reset the monitor") { nav.confirmReset = false; model.factoryReset() }.buttonStyle(PillButton(primary: true))
                        Button("Cancel") { nav.confirmReset = false }.buttonStyle(PillButton())
                    }
                } else {
                    Button("Factory reset…") { nav.confirmReset = true }.buttonStyle(PillButton())
                }
            }
            Text("Legion Control is an independent app. It is not made or supported by Lenovo.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

// MARK: Shared pieces

struct SettingBlock<Content: View>: View {
    let title: String, symbol: String
    var detail: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).font(.system(size: 14, weight: .semibold))
            if let detail {
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            content
        }
    }
}

struct ResolutionPicker: View {
    @ObservedObject var tools: ToolsModel
    let mode: CGDisplayMode
    /// Marks the size with the right shape for PbP.
    var inPbP = false

    var body: some View {
        HStack {
            Picker("Resolution", selection: Binding(get: { CGSize(width: mode.width, height: mode.height) }, set: { tools.setSize($0) })) {
                ForEach(tools.sizes, id: \.self) { size in
                    let best = inPbP && size == tools.bestHalfSize
                    Text(verbatim: "\(Int(size.width)) x \(Int(size.height))" + (best ? " (best)" : "")).tag(size)
                }
            }
            Picker("Refresh rate", selection: Binding(get: { Int(mode.refreshRate.rounded()) }, set: { tools.setRefresh($0) })) {
                ForEach(tools.refreshRates, id: \.self) { Text("\($0) Hz").tag($0) }
            }
        }
        .labelsHidden().frame(maxWidth: 330)
        RevertPrompt(tools: tools)
    }
}

struct RevertPrompt: View {
    @ObservedObject var tools: ToolsModel

    var body: some View {
        if let left = tools.revertIn {
            HStack {
                Text("Going back in \(left) s").font(.system(size: 12))
                Button("Keep") { tools.keepMode() }.buttonStyle(PillButton(primary: true))
                Button("Go back") { tools.revertMode() }.buttonStyle(PillButton())
            }
        }
    }
}

struct SliderRow: View {
    @ObservedObject var model: MonitorModel
    let code: VCP

    var body: some View {
        if let v = model.values[code] {
            SettingBlock(title: code.title, symbol: code.symbol) {
                HStack(spacing: 20) {
                    Slider(value: Binding(get: { Double(v) }, set: { model.set(code, UInt16($0.rounded())) }), in: 0...100)
                        .controlSize(.small).frame(maxWidth: 300).accessibilityLabel(code.title)
                    Text("\(v)%").font(.system(size: 13)).monospacedDigit()
                }
            }
            .disabled(model.isLocked(code)).opacity(model.isLocked(code) ? 0.45 : 1)
        }
    }
}

struct IconChoice: View {
    let name: String, symbol: String, selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 17))
                    .frame(width: 42, height: 42)
                    .foregroundStyle(selected ? Theme.accentText : .primary)
                    .background(selected ? Theme.accent.opacity(0.18) : .clear, in: Circle())
                    .overlay(Circle().stroke(selected ? Theme.accent : Color.secondary, lineWidth: 1.5))
                Text(name).font(.system(size: 11)).lineLimit(1)
            }
            .frame(width: 62).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ColourRow: View {
    @ObservedObject var model: MonitorModel

    private func symbol(_ v: UInt16) -> String {
        switch v {
        case 0x05: "sunset"
        case 0x08: "snowflake"
        case 0x01: "camera.aperture"
        case 0x0F: "film"
        case 0x0B: "slider.horizontal.3"
        default: "circle.lefthalf.filled"
        }
    }

    var body: some View {
        if let current = model.values[.colourMode] {
            SettingBlock(title: "Color Gamut & Color Temperature", symbol: "camera.filters") {
                HStack(spacing: 4) {
                    ForEach(VCP.colourMode.options, id: \.value) { o in
                        IconChoice(name: o.name, symbol: symbol(o.value), selected: o.value == current) { model.set(.colourMode, o.value) }
                    }
                }
            }
        }
    }
}

struct OptionRow: View {
    @ObservedObject var model: MonitorModel
    let code: VCP

    var body: some View {
        if let current = model.values[code] {
            SettingBlock(title: code.title, symbol: code.symbol) {
                Chips(options: code.options, current: current) { model.set(code, $0) }
            }
            .disabled(model.isLocked(code)).opacity(model.isLocked(code) ? 0.45 : 1)
        }
    }
}

struct Chips: View {
    let options: [(value: UInt16, name: String)]
    let current: UInt16
    let pick: (UInt16) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(options, id: \.value) { o in
                Button { pick(o.value) } label: {
                    Text(o.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                        .foregroundStyle(o.value == current ? .white : .primary)
                        .background(o.value == current ? Theme.accent : Theme.card, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(o.value == current ? .isSelected : [])
            }
        }
        .frame(maxWidth: 380)
    }
}

/// Leaving this Mac's input makes its picture disappear, so ask first.
struct VideoSignal: View {
    @ObservedObject var model: MonitorModel

    var body: some View {
        if let current = model.values[.input] {
            SettingBlock(title: "Video Signal", symbol: "cable.connector") {
                Chips(options: VCP.input.options, current: current) { if $0 != current { model.confirmInput = $0 } }
                if let target = model.confirmInput {
                    Text("This Mac's picture will leave the monitor. To come back, you may need the monitor's own buttons.")
                        .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Switch to \(VCP.input.options.first { $0.value == target }?.name ?? "input")") {
                            model.set(.input, target); model.confirmInput = nil
                        }
                        .buttonStyle(PillButton(primary: true))
                        Button("Cancel") { model.confirmInput = nil }.buttonStyle(PillButton())
                    }
                }
            }
        }
    }
}

struct PillButton: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
            .padding(.horizontal, 16).padding(.vertical, 7)
            .foregroundStyle(primary ? .white : Theme.accentText)
            .background(primary ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(primary ? Theme.accent : Theme.accentText, lineWidth: 1.5))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Capsule())
    }
}

struct MonitorPicture: View {
    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 6)
                .fill(LinearGradient(colors: [Theme.navy, Theme.accent], startPoint: .bottomLeading, endPoint: .topTrailing))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.black, lineWidth: 5))
                .aspectRatio(21 / 9, contentMode: .fit)
            Rectangle().fill(.black).frame(width: 18, height: 24)
            Capsule().fill(.black).frame(width: 110, height: 6)
        }
        .accessibilityHidden(true)
    }
}
