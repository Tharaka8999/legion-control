import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class MonitorModel: ObservableObject {
    @Published private(set) var connected = false
    @Published private(set) var loading = true
    @Published private(set) var values: [VCP: UInt16] = [:]
    @Published private(set) var hdrOn: Bool?
    @Published private(set) var switchingHDR = false
    @Published private(set) var firmware: String?
    @Published private(set) var hoursUsed: Int?
    @Published private(set) var applying = false
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var message: String?
    /// An input the user picked but has not confirmed yet.
    @Published var confirmInput: UInt16?

    private let bus = DDCBus()
    private var hdrBeforeSplit = false
    /// Called with the split mode each time it is read, including changes made on the monitor itself.
    var onSplitRead: ((UInt16) -> Void)?
    private var pending: [VCP: UInt16] = [:]
    private var worker: Task<Void, Never>?
    private var displayChange: Task<Void, Never>?

    init() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysChanged() }
        }
        Task { await refresh() }
    }

    var isSending: Bool { worker != nil }

    func isLocked(_ code: VCP) -> Bool { hdrOn == true && VCP.ignoredInHDR.contains(code) }

    func refresh() async {
        guard worker == nil, !applying else { return }
        hdrOn = SystemHDR.isOn
        connected = await bus.reconnect()
        if connected { await readAll() } else { values = [:] }
        loading = false
    }

    private func readAll() async {
        if firmware == nil, let v = await bus.readInfo(0xC9) { firmware = "\(v >> 8).\(v & 0xFF)" }
        if let v = await bus.readInfo(0xC0) { hoursUsed = Int(v) }
        for code in VCP.allCases {
            let v = await bus.read(code)
            if pending[code] == nil { values[code] = v }
        }
        // During a switch the monitor is still reconnecting; setPictureSplit reports when it is ready.
        if !applying, let split = values[.pictureSplit] { onSplitRead?(split) }
    }

    private func displaysChanged() {
        displayChange?.cancel()
        displayChange = Task {
            try? await Task.sleep(for: .seconds(1.5)) // the link needs a moment after a mode change
            while worker != nil || applying, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
            if !Task.isCancelled { await refresh() }
        }
    }

    /// Shows the new value at once, sends only the newest one while dragging, then reads back
    /// what the monitor really did.
    func set(_ code: VCP, _ value: UInt16) {
        guard values[code] != value else { return }
        message = nil
        values[code] = value
        pending[code] = value
        if worker == nil { worker = Task { await drain() } }
    }

    private func drain() async {
        var sent: [VCP: UInt16] = [:]
        while !pending.isEmpty {
            while let (code, value) = pending.first {
                pending[code] = nil
                await bus.write(code, value)
                sent[code] = value
            }
            try? await Task.sleep(for: .milliseconds(400))
            guard pending.isEmpty else { continue }
            for (code, wanted) in sent where code != .input {
                var actual = await bus.read(code)
                // The monitor can be slow to report a change, so look again before calling it refused.
                for _ in 0..<2 where actual != wanted && pending[code] == nil {
                    try? await Task.sleep(for: .milliseconds(500))
                    actual = await bus.read(code)
                }
                guard pending[code] == nil else { continue }
                values[code] = actual
                if actual != wanted {
                    message = actual == nil
                        ? "The monitor stopped answering."
                        : "The monitor didn't accept the \(code.title.lowercased()) change. Another setting may be locking it."
                }
            }
            if sent.keys.contains(where: VCP.affectsOthers.contains) { await readAll() }
            sent = [:]
        }
        worker = nil
    }

    func nudge(_ code: VCP, by step: Int) {
        guard let v = values[code] else { return }
        if isLocked(code) { message = "Turn HDR off to change \(code.title.lowercased())."; return }
        set(code, UInt16(min(100, max(0, Int(v) + step))))
    }

    /// Makes macOS offer 3440x1440 even while the monitor still describes itself as half width.
    func useFullSize(_ on: Bool) async -> Bool { await bus.useFullSize(on) }

    /// The monitor re-announces itself when split picture changes, and macOS then drops HDR.
    /// Put HDR back when returning to a single picture.
    func setPictureSplit(_ value: UInt16) {
        guard !applying, values[.pictureSplit] != value else { return }
        message = nil
        applying = true
        if values[.pictureSplit] == 0 { hdrBeforeSplit = SystemHDR.isOn == true }
        values[.pictureSplit] = value
        Task {
            await bus.write(.pictureSplit, value)
            try? await Task.sleep(for: .seconds(4))
            // The old connection is dead once the monitor re-announces itself, so reconnect until it answers.
            var resent = false
            for _ in 0..<12 {
                let actual = await bus.reconnect() ? await bus.read(.pictureSplit) : nil
                if actual == value { onSplitRead?(value); break } // before HDR comes back
                if actual != nil, !resent {
                    resent = true
                    await bus.write(.pictureSplit, value)
                    try? await Task.sleep(for: .seconds(3))
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
            if value == 0, hdrBeforeSplit, SystemHDR.isOn == false {
                SystemHDR.set(true)
                try? await Task.sleep(for: .seconds(4))
            }
            applying = false
            await refresh()
            // No answer is not a refusal: the picture may still be changing size, which reads everything again.
            if let actual = values[.pictureSplit], actual != value { message = "The monitor didn't accept the PiP/PbP change." }
        }
    }

    func currentProfile() -> [String: UInt16] {
        Dictionary(uniqueKeysWithValues: VCP.profileOrder.compactMap { c in values[c].map { ("\(c)", $0) } })
    }

    func apply(_ profile: Profile) async {
        guard !applying else { return }
        applying = true
        message = nil
        var skipped: [String] = [], refused: [String] = []
        for code in VCP.profileOrder {
            guard let wanted = profile.values["\(code)"], isValid(code, wanted) else { continue }
            // Colour gains only exist in the Custom colour mode.
            if [.red, .green, .blue].contains(code), profile.values["colourMode"] != 0x0B { continue }
            if await bus.read(code) == wanted { continue }
            if isLocked(code) { skipped.append(code.title.lowercased()); continue }
            await bus.write(code, wanted)
            try? await Task.sleep(for: .milliseconds(VCP.affectsOthers.contains(code) ? 600 : 300))
            var actual = await bus.read(code)
            if actual != wanted {
                try? await Task.sleep(for: .milliseconds(500))
                actual = await bus.read(code)
            }
            if actual != wanted { refused.append(code.title.lowercased()) }
        }
        await readAll()
        applying = false
        if !skipped.isEmpty {
            message = "\(profile.name): HDR is on, so these were skipped: \(skipped.joined(separator: ", "))."
        } else if !refused.isEmpty {
            message = "\(profile.name): the monitor refused \(refused.joined(separator: ", "))."
        } else {
            message = "\(profile.name) applied."
        }
    }

    /// Profiles can be imported from files, so never send a value the monitor doesn't advertise.
    private func isValid(_ code: VCP, _ value: UInt16) -> Bool {
        if code == .dynamicContrast { return value <= 1 }
        return code.options.isEmpty ? value <= 100 : code.options.contains { $0.value == value }
    }

    func factoryReset() {
        guard !applying else { return }
        applying = true
        Task {
            await bus.factoryReset()
            try? await Task.sleep(for: .seconds(5))
            applying = false
            await refresh()
            message = "Factory reset sent. Check the settings shown here."
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            message = "macOS refused the login item: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setHDR(_ on: Bool) {
        message = nil
        switchingHDR = true
        SystemHDR.set(on)
        Task {
            try? await Task.sleep(for: .seconds(4))
            await refresh()
            switchingHDR = false
            if hdrOn != on { message = "macOS didn't switch HDR. Try System Settings > Displays." }
        }
    }
}
