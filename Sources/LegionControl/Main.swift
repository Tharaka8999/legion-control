import SwiftUI

@main
enum Main {
    @MainActor static func main() async {
        let args = CommandLine.arguments
        if args.contains("--status") { await status(); return }
        if let i = args.firstIndex(of: "--set"), args.count > i + 2 { await set(args[i + 1], args[i + 2]); return }
        if let i = args.firstIndex(of: "--hdr"), args.count > i + 1, ["on", "off"].contains(args[i + 1]) {
            SystemHDR.set(args[i + 1] == "on")
            try? await Task.sleep(for: .seconds(4))
            print("macOS HDR: \(SystemHDR.isOn.map { $0 ? "on" : "off" } ?? "unavailable")")
            return
        }
        if let i = args.firstIndex(of: "--snapshot"), args.count > i + 1 { await snapshot(args[i + 1]); return }
        if args.contains("--selftest") {
            // A running app, because macOS only reports display changes to one.
            NSApplication.shared.setActivationPolicy(.accessory)
            Task { await selftest(args) }
            NSApplication.shared.run()
        }
        LegionControlApp.main()
    }

    /// Changes settings on the real monitor through the app's own code and checks they come back.
    @MainActor private static func selftest(_ args: [String]) async {
        _ = NSApplication.shared
        let model = MonitorModel()
        while model.loading { try? await Task.sleep(for: .milliseconds(100)) }
        guard model.connected else { print("Legion 34W-2c not found"); exit(1) }
        if model.values[.pictureSplit] != 0 {
            print("Turn PiP/PbP off first."); exit(2)
        }
        let before = model.values, hdr = model.hdrOn
        var failed = false
        func check(_ name: String, _ ok: Bool) { print("\(ok ? "PASS" : "FAIL")  \(name)"); if !ok { failed = true } }

        let profile = Profile(name: "Self-test", values: model.currentProfile())
        for round in 1...5 where !args.contains("pbp") {
            let gamma: UInt16 = before[.gamma] == 0x6400 ? 0x7800 : 0x6400
            let response: UInt16 = before[.responseTime] == 3 ? 4 : 3
            model.set(.gamma, gamma)
            model.set(.responseTime, response)
            while model.isSending { try? await Task.sleep(for: .milliseconds(50)) }
            check("round \(round): gamma and response time changed",
                  model.values[.gamma] == gamma && model.values[.responseTime] == response && model.message == nil)
            print("      gamma \(String(describing: model.values[.gamma])) want \(gamma), response \(String(describing: model.values[.responseTime])) want \(response), message \(model.message ?? "none")")
            await model.apply(profile)
            print("      after profile: \(model.message ?? "none")")
        }
        if args.contains("quick") { exit(failed ? 1 : 0) }
        check("profile restored every setting", model.values == before)

        let tools = ToolsModel(monitor: model, persist: false)
        let size = { (tools.currentMode?.width ?? 0, tools.currentMode?.height ?? 0, tools.currentMode?.refreshRate ?? 0) }
        let sizeBefore = size()
        for mode: UInt16 in [0x200, 0] where args.contains("pbp") { // takes the picture away for a while, so only on request
            model.setPictureSplit(mode)
            while model.applying { try? await Task.sleep(for: .milliseconds(200)) }
            let started = Date()
            try? await Task.sleep(for: .seconds(1))
            while tools.isSettling { try? await Task.sleep(for: .milliseconds(200)) }
            print("      settled after \(Int(Date().timeIntervalSince(started))) s at \(size()), \(tools.message ?? "no message")")
            check("picture split is \(mode == 0 ? "off" : "PbP")", model.values[.pictureSplit] == mode)
            tools.loadModes()
            if mode == 0x200 {
                check("the best half-screen size was chosen by itself in PbP", CGSize(width: size().0, height: size().1) == tools.bestHalfSize)
                let other = tools.sizes.first { $0 != tools.bestHalfSize } ?? .zero
                tools.setSize(other)
                try? await Task.sleep(for: .seconds(3))
                tools.keepMode()
                try? await Task.sleep(for: .seconds(7)) // long enough for the automatic choice to interfere
                tools.loadModes()
                check("a size picked by hand in PbP stays", CGSize(width: size().0, height: size().1) == other)
            } else {
                check("resolution came back after PbP", size() == sizeBefore)
            }
            print("      HDR: \(SystemHDR.isOn.map { $0 ? "on" : "off" } ?? "unavailable")")
        }
        if args.contains("pbp") { exit(failed ? 1 : 0) }
        let rate = tools.currentMode?.refreshRate
        if let other = tools.refreshRates.first(where: { $0 != Int((rate ?? 0).rounded()) }) {
            tools.setRefresh(other)
            try? await Task.sleep(for: .seconds(3))
            tools.loadModes()
            check("refresh rate switched to \(other) Hz", Int((tools.currentMode?.refreshRate ?? 0).rounded()) == other)
            try? await Task.sleep(for: .seconds(13)) // nobody presses Keep, so it must go back alone
            tools.loadModes()
            check("refresh rate went back by itself", tools.currentMode?.refreshRate == rate)
        }
        await model.refresh()
        check("HDR is as it was", SystemHDR.isOn == hdr)
        check("all settings are as they were", model.values == before)
        exit(failed ? 1 : 0)
    }

    /// Renders each page to a PNG in a folder, to check the layout without screen recording permission.
    @MainActor private static func snapshot(_ folder: String) async {
        _ = NSApplication.shared
        let model = MonitorModel(), nav = Navigation()
        let tools = ToolsModel(monitor: model, persist: false)
        while model.loading { try? await Task.sleep(for: .milliseconds(100)) }
        tools.saved.profiles = [Profile(name: "Example", values: model.currentProfile())]
        for dark in [false, true] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for tab in Tab.allCases {
                nav.tab = tab
                let height: CGFloat = tab == .about || tab == .more ? 640 : 1080
                await render(MainWindow(model: model, tools: tools, nav: nav), CGSize(width: 1000, height: height),
                             "\(folder)/\(dark ? "dark" : "light")-\(tab).png")
            }
        }
    }

    @MainActor private static func render(_ root: some View, _ size: CGSize, _ path: String) async {
        let view = NSHostingView(rootView: root)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.setContentSize(size)
        try? await Task.sleep(for: .milliseconds(400))
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    @MainActor private static func status() async {
        let bus = DDCBus()
        guard await bus.reconnect() else { print("Legion 34W-2c not found"); exit(1) }
        print("macOS HDR: \(SystemHDR.isOn.map { $0 ? "on" : "off" } ?? "unavailable")")
        for code in VCP.allCases {
            let v = await bus.read(code)
            let name = code.options.first { $0.value == v }?.name
            print("\(code) = \(v.map(String.init) ?? "no answer")\(name.map { " (\($0))" } ?? "")")
        }
    }

    /// `--set brightness 50`: prints what the monitor reports afterwards; exits 1 if it was ignored.
    @MainActor private static func set(_ name: String, _ raw: String) async {
        guard let code = VCP.allCases.first(where: { "\($0)" == name }), let value = UInt16(raw),
              code.options.isEmpty ? value <= 100 : code.options.contains(where: { $0.value == value })
        else { print("Unknown setting or value"); exit(2) }
        let bus = DDCBus()
        guard await bus.reconnect() else { print("Legion 34W-2c not found"); exit(1) }
        await bus.write(code, value)
        try? await Task.sleep(for: .milliseconds(500))
        let actual = await bus.read(code)
        print("\(name): asked \(value), monitor reports \(actual.map(String.init) ?? "no answer")")
        exit(actual == value ? 0 : 1)
    }
}

struct LegionControlApp: App {
    @StateObject private var model: MonitorModel
    @StateObject private var tools: ToolsModel
    @StateObject private var nav = Navigation()

    init() {
        let m = MonitorModel()
        _model = StateObject(wrappedValue: m)
        _tools = StateObject(wrappedValue: ToolsModel(monitor: m))
    }

    var body: some Scene {
        Window("Legion Control", id: "main") { MainWindow(model: model, tools: tools, nav: nav) }
            .windowStyle(.hiddenTitleBar)
            .defaultSize(width: 1000, height: 680)
        MenuBarExtra("Legion Control", systemImage: "display") { PanelView(model: model, tools: tools) }
            .menuBarExtraStyle(.window)
    }
}
