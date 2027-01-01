import AppKit
import Carbon.HIToolbox
import SwiftUI

struct Profile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var values: [String: UInt16]
}

struct ScheduleSlot: Codable, Identifiable, Equatable {
    var id = UUID()
    var minuteOfDay: Int
    var profileID: UUID
}

enum Corner: Int, Codable, CaseIterable { case topLeft, topRight, bottomLeft, bottomRight }

/// Window zones as (start, width) fractions of the screen.
enum Partition: Int, Codable, CaseIterable {
    case halves, thirds, wideLeft, wideRight, centre

    var name: String {
        switch self {
        case .halves: "1:1"
        case .thirds: "1:1:1"
        case .wideLeft: "2:1"
        case .wideRight: "1:2"
        case .centre: "1:2:1"
        }
    }

    var zones: [(x: CGFloat, w: CGFloat)] {
        switch self {
        case .halves: [(0, 0.5), (0.5, 0.5)]
        case .thirds: [(0, 1 / 3), (1 / 3, 1 / 3), (2 / 3, 1 / 3)]
        case .wideLeft: [(0, 2 / 3), (2 / 3, 1 / 3)]
        case .wideRight: [(0, 1 / 3), (1 / 3, 2 / 3)]
        case .centre: [(0, 0.25), (0.25, 0.5), (0.75, 0.25)]
        }
    }
}

struct SavedState: Codable {
    var profiles: [Profile] = []
    var schedule: [ScheduleSlot] = []
    var scheduleOn = false
    var reminderOn = false
    var reminderMinutes = 45
    var shortcutsOn = false
    var aimStyle = 0
    var corner = Corner.topRight
    var countdownMinutes = 0
    var partition = Partition.halves
    /// The mode last used with a single picture, to go back to after PbP.
    var fullMode: SavedMode?
    /// PbP was on and its resolution already settled, so a relaunch leaves it alone.
    var inPbP: Bool?
}

struct SavedMode: Codable, Equatable {
    var width: Int, height: Int, refreshRate: Double
}

@MainActor
func legionScreen() -> NSScreen? {
    NSScreen.screens.first {
        guard let id = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return false }
        return CGDisplayVendorNumber(id) == UInt32(legionVendor) && CGDisplayModelNumber(id) == UInt32(legionProduct)
    }
}

/// Everything that is about the desktop rather than the monitor's own settings.
@MainActor
final class ToolsModel: ObservableObject {
    @Published var saved: SavedState { didSet { save(); savedChanged(from: oldValue) } }
    @Published var aimOn = false { didSet { updateOverlays() } }
    @Published var timerOn = false { didSet { timerStart = Date(); updateOverlays() } }
    @Published var hardwareOn = false { didSet { updateOverlays() } }
    @Published var newProfileName = ""
    @Published var newSlotTime = Calendar.current.startOfDay(for: Date()).addingTimeInterval(9 * 3600)
    @Published var newSlotProfile: UUID?
    @Published var message: String?
    @Published private(set) var modes: [CGDisplayMode] = []
    @Published private(set) var currentMode: CGDisplayMode?
    @Published private(set) var revertIn: Int?

    private(set) var timerStart = Date()
    private let monitor: MonitorModel
    private let file: URL
    private let persist: Bool
    private var aimPanel: NSPanel?
    private var statusPanel: NSPanel?
    private var reminderPanel: NSPanel?
    private var lastApp: NSRunningApplication?
    private var lastFired = ""
    private var nextReminder = Date.distantFuture
    private var previousMode: CGDisplayMode?
    private var revertTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    /// `persist: false` is for rendering previews without touching the user's data.
    init(monitor: MonitorModel, persist: Bool = true) {
        self.monitor = monitor
        self.persist = persist
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        file = support.appendingPathComponent("LegionControl/settings.json")
        var loaded = SavedState()
        if persist, let data = try? Data(contentsOf: file) {
            if let s = try? JSONDecoder().decode(SavedState.self, from: data) {
                loaded = s
            } else {
                // Keep an unreadable file instead of overwriting it with defaults.
                try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))"))
            }
        }
        saved = loaded
        loadModes()
        monitor.onSplitRead = { [weak self] in self?.splitRead($0) }
        guard persist else { return }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                if let app, app.processIdentifier != getpid() { self?.lastApp = app }
            }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.loadModes(); self?.updateOverlays() }
        })
        HotKeys.handler = { [weak self] in self?.shortcut($0) }
        if saved.shortcutsOn { registerShortcuts() }
        resetReminder()
        Task { [weak self] in
            while let self {
                self.tick()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func save() {
        guard persist else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(saved).write(to: file, options: .atomic)
        } catch {
            message = "Couldn't save: \(error.localizedDescription)"
        }
    }

    private func savedChanged(from old: SavedState) {
        guard persist else { return }
        if old.shortcutsOn != saved.shortcutsOn { saved.shortcutsOn ? registerShortcuts() : HotKeys.unregisterAll() }
        if old.reminderOn != saved.reminderOn || old.reminderMinutes != saved.reminderMinutes { resetReminder() }
        if old.aimStyle != saved.aimStyle || old.corner != saved.corner || old.countdownMinutes != saved.countdownMinutes {
            if old.countdownMinutes != saved.countdownMinutes { timerStart = Date() }
            updateOverlays()
        }
    }

    // MARK: Profiles

    func addProfile() {
        let name = newProfileName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        saved.profiles.append(Profile(name: name, values: monitor.currentProfile()))
        newProfileName = ""
    }

    func delete(_ profile: Profile) {
        saved.profiles.removeAll { $0.id == profile.id }
        saved.schedule.removeAll { $0.profileID == profile.id }
        if newSlotProfile == profile.id { newSlotProfile = nil }
    }

    func export(_ profile: Profile) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = profile.name.replacingOccurrences(of: "/", with: "-") + ".json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try JSONEncoder().encode(profile).write(to: url) } catch { message = error.localizedDescription }
    }

    func importProfile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url), var p = try? JSONDecoder().decode(Profile.self, from: data) else {
            message = "That file isn't a Legion Control profile."
            return
        }
        p.id = UUID()
        saved.profiles.append(p)
    }

    // MARK: Schedule and break reminder

    func addSlot() {
        guard let id = newSlotProfile else { return }
        let c = Calendar.current.dateComponents([.hour, .minute], from: newSlotTime)
        let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        saved.schedule.removeAll { $0.minuteOfDay == minute }
        saved.schedule.append(ScheduleSlot(minuteOfDay: minute, profileID: id))
        saved.schedule.sort { $0.minuteOfDay < $1.minuteOfDay }
    }

    private func resetReminder() {
        nextReminder = saved.reminderOn ? Date().addingTimeInterval(Double(saved.reminderMinutes) * 60) : .distantFuture
    }

    private func tick() {
        let now = Date()
        if saved.scheduleOn {
            let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: now)
            let key = "\(c)"
            let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            if key != lastFired, let slot = saved.schedule.first(where: { $0.minuteOfDay == minute }),
               let profile = saved.profiles.first(where: { $0.id == slot.profileID }) {
                lastFired = key
                Task { await monitor.apply(profile) }
            }
        }
        if now >= nextReminder {
            resetReminder()
            showReminder()
        }
    }

    private func showReminder() {
        guard let screen = legionScreen() ?? NSScreen.main else { return }
        let panel = makePanel(ReminderView(), size: CGSize(width: 340, height: 70))
        panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - 170, y: screen.visibleFrame.maxY - 90))
        panel.orderFrontRegardless()
        reminderPanel = panel
        Task { try? await Task.sleep(for: .seconds(12)); panel.orderOut(nil) }
    }

    // MARK: Overlays

    private func makePanel(_ view: some View, size: CGSize) -> NSPanel {
        let p = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.contentView = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        return p
    }

    private func updateOverlays() {
        guard persist else { return }
        aimPanel?.orderOut(nil); aimPanel = nil
        statusPanel?.orderOut(nil); statusPanel = nil
        guard let screen = legionScreen() else { return }
        if aimOn {
            let p = makePanel(AimPoint(style: saved.aimStyle), size: CGSize(width: 60, height: 60))
            p.setFrameOrigin(NSPoint(x: screen.frame.midX - 30, y: screen.frame.midY - 30))
            p.orderFrontRegardless()
            aimPanel = p
        }
        if timerOn || hardwareOn {
            let size = CGSize(width: 190, height: 80), f = screen.visibleFrame
            let right = saved.corner == .topRight || saved.corner == .bottomRight
            let top = saved.corner == .topLeft || saved.corner == .topRight
            let p = makePanel(
                StatusOverlay(showTimer: timerOn, showHardware: hardwareOn, start: timerStart, countdown: saved.countdownMinutes,
                              alignment: Alignment(horizontal: right ? .trailing : .leading, vertical: top ? .top : .bottom)),
                size: size)
            p.setFrameOrigin(NSPoint(x: right ? f.maxX - size.width - 12 : f.minX + 12, y: top ? f.maxY - size.height - 12 : f.minY + 12))
            p.orderFrontRegardless()
            statusPanel = p
        }
    }

    // MARK: Desktop partition

    func snap(toZone index: Int) {
        let zones = saved.partition.zones
        guard zones.indices.contains(index), mayMoveWindows() else { return }
        let front = NSWorkspace.shared.frontmostApplication
        guard let app = front?.processIdentifier == getpid() ? lastApp : front else { return }
        var ref: CFTypeRef?
        let element = AXUIElementCreateApplication(app.processIdentifier)
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else {
            message = "\(app.localizedName ?? "That app") has no window to move."
            return
        }
        move(ref as! AXUIElement, to: zones[index])
        message = nil
    }

    /// Puts the two front windows on the monitor next to each other, the front one on the left.
    func sideBySide() {
        guard mayMoveWindows(), let id = displayID else { return }
        let screen = CGDisplayBounds(id)
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var found: [AXUIElement] = []
        for info in list where found.count < 2 { // front to back
            guard info[kCGWindowLayer as String] as? Int == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let box = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: box),
                  screen.contains(CGPoint(x: frame.midX, y: frame.midY)),
                  let window = Self.window(of: pid, at: frame), !found.contains(where: { CFEqual($0, window) }) else { continue }
            found.append(window)
        }
        guard found.count == 2 else {
            message = "Open two windows on the monitor first."
            return
        }
        for (window, zone) in zip(found, Partition.halves.zones) { move(window, to: zone) }
        message = nil
    }

    private func mayMoveWindows() -> Bool {
        if AXIsProcessTrusted() { return true }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        message = "Moving windows needs System & App Protection Override (System Settings > Privacy & Security). It's a very broad permission. The Window > Move & Resize menu in most apps does halves without it."
        return false
    }

    /// The ordinary window an app has at this position. Dialogs and palettes are left alone.
    private static func window(of pid: pid_t, at frame: CGRect) -> AXUIElement? {
        func value(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
            var ref: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, name as CFString, &ref) == .success ? ref : nil
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1) // a hung app must not freeze this one
        return (value(app, kAXWindowsAttribute) as? [AXUIElement])?.first { w in
            guard value(w, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
                  let p = value(w, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
                  let s = value(w, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return false }
            var origin = CGPoint.zero, size = CGSize.zero
            AXValueGetValue(p as! AXValue, .cgPoint, &origin)
            AXValueGetValue(s as! AXValue, .cgSize, &size)
            return abs(origin.x - frame.minX) < 3 && abs(origin.y - frame.minY) < 3
                && abs(size.width - frame.width) < 3 && abs(size.height - frame.height) < 3
        }
    }

    private func move(_ window: AXUIElement, to z: (x: CGFloat, w: CGFloat)) {
        guard let screen = legionScreen(), let primary = NSScreen.screens.first else { return }
        let f = screen.visibleFrame
        // Accessibility coordinates start at the top left of the primary screen.
        var origin = CGPoint(x: f.minX + f.width * z.x, y: primary.frame.maxY - f.maxY)
        var size = CGSize(width: f.width * z.w, height: f.height)
        // Position is set twice: the first move can be clamped while the window has its old size.
        for pass in 0..<2 {
            if let v = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, v) }
            if pass == 0, let v = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, v) }
        }
    }

    // MARK: Shortcuts

    private func registerShortcuts() {
        if !HotKeys.registerAll() { message = "Some shortcut keys are already used by another app." }
    }

    private func shortcut(_ key: HotKeys.Key) {
        switch key {
        case .brighter: monitor.nudge(.brightness, by: 5)
        case .dimmer: monitor.nudge(.brightness, by: -5)
        case .aim: aimOn.toggle()
        case .timer: timerOn.toggle()
        case .hardware: hardwareOn.toggle()
        case .zone1: snap(toZone: 0)
        case .zone2: snap(toZone: 1)
        case .zone3: snap(toZone: 2)
        }
    }

    // MARK: Resolution and refresh rate

    private var displayID: CGDirectDisplayID? {
        // Asked directly, because NSScreen lags behind while the monitor reconnects.
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first {
            CGDisplayVendorNumber($0) == UInt32(legionVendor) && CGDisplayModelNumber($0) == UInt32(legionProduct)
        }
    }

    func loadModes() {
        guard let id = displayID else { modes = []; currentMode = nil; return }
        currentMode = CGDisplayCopyDisplayMode(id)
        modes = ((CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode]) ?? []).filter { $0.isUsableForDesktopGUI() && $0.width >= 1280 }
    }

    /// Sizes, largest first.
    var sizes: [CGSize] {
        Set(modes.map { [$0.width, $0.height] }).sorted { ($0[0], $0[1]) > ($1[0], $1[1]) }.map { CGSize(width: $0[0], height: $0[1]) }
    }

    var refreshRates: [Int] {
        guard let c = currentMode else { return [] }
        return Set(modes.filter { $0.width == c.width && $0.height == c.height }.map { Int($0.refreshRate.rounded()) }).sorted(by: >)
    }

    func setSize(_ size: CGSize) {
        let rate = currentMode?.refreshRate ?? 60
        let candidates = modes.filter { $0.width == Int(size.width) && $0.height == Int(size.height) }
        if let m = candidates.min(by: { abs($0.refreshRate - rate) < abs($1.refreshRate - rate) }) { switchMode(m) }
    }

    func setRefresh(_ rate: Int) {
        guard let c = currentMode else { return }
        if let m = modes.first(where: { $0.width == c.width && $0.height == c.height && Int($0.refreshRate.rounded()) == rate }) { switchMode(m) }
    }

    // Switching PbP in the monitor's own menu makes it offer 1720x1440 (and take 3440x1440 away).
    // The DDC command changes the picture but not what is offered, so the app replaces the monitor's
    // description with the full-size one when PbP is off, and removes it again when PbP is on.
    private static let exactHalf = CGSize(width: 1720, height: 1440)
    private static let closestHalf = CGSize(width: 1280, height: 1024)
    private static let fullSize = CGSize(width: 3440, height: 1440)

    private var lastSplit: UInt16?
    /// The split mode whose resolution is still being settled.
    private var settling: UInt16?
    var isSettling: Bool { settling != nil }
    /// The right size was not offered last time; look again when the monitor's list changes.
    private var compromised = false
    /// Replacing the description didn't help, so don't try again until something changes.
    private var descriptionFailed = false
    private var splitTask: Task<Void, Never>?

    private func fastest(_ size: CGSize) -> CGDisplayMode? {
        modes.filter { $0.width == Int(size.width) && $0.height == Int(size.height) }.max { $0.refreshRate < $1.refreshRate }
    }

    /// The size with the right shape for PbP, out of those offered now.
    var bestHalfSize: CGSize { fastest(Self.exactHalf) == nil ? Self.closestHalf : Self.exactHalf }

    private func idealMode(_ split: UInt16) -> CGDisplayMode? {
        if split == 0x200 { return fastest(Self.exactHalf) }
        guard let full = fastest(Self.fullSize) else { return nil }
        let f = saved.fullMode
        return modes.first { $0.width == f?.width && $0.height == f?.height && $0.refreshRate == f?.refreshRate } ?? full
    }

    private func isCurrent(_ m: CGDisplayMode) -> Bool {
        currentMode.map { $0.width == m.width && $0.height == m.height && $0.refreshRate == m.refreshRate } ?? false
    }

    /// Follows PbP on and off. Acts only when it changes, so a resolution picked by hand is left alone.
    /// The monitor drops off for a moment when PbP changes and can undo a new resolution,
    /// so this looks again until the right one has held.
    private func splitRead(_ value: UInt16) {
        guard value != settling else { return }
        splitTask?.cancel()
        settling = nil
        loadModes()
        let inPbP = value == 0x200
        if lastSplit == nil, inPbP == (saved.inPbP ?? false) {
            lastSplit = value
            compromised = inPbP && currentMode?.width == Int(Self.closestHalf.width)
        }
        let offered = idealMode(value) != nil
        if offered || value != lastSplit { descriptionFailed = false }
        if value == lastSplit, offered ? !compromised : descriptionFailed {
            if !inPbP, let c = currentMode, fastest(Self.fullSize) != nil {
                let mode = SavedMode(width: c.width, height: c.height, refreshRate: c.refreshRate)
                if saved.fullMode != mode { saved.fullMode = mode }
            }
            return
        }
        settling = value
        splitTask = Task { [weak self] in
            var held = 0, replaced = false
            for round in 0..<15 {
                guard let self, !Task.isCancelled else { return }
                self.loadModes()
                // Give the monitor a moment to offer the right size by itself first.
                if round >= 2, !replaced, self.currentMode != nil, self.idealMode(value) == nil {
                    replaced = true
                    _ = await self.monitor.useFullSize(!inPbP)
                    try? await Task.sleep(for: .seconds(2))
                    continue
                }
                if let target = self.idealMode(value) ?? (inPbP ? self.fastest(Self.closestHalf) : nil) {
                    if self.isCurrent(target) {
                        held += 1
                        if held == 3 { break }
                    } else {
                        held = 0
                        self.cancelRevert()
                        _ = self.configure(target, .permanently)
                    }
                } else {
                    held = 0
                }
                try? await Task.sleep(for: .seconds(1))
            }
            guard let self, !Task.isCancelled else { return }
            self.loadModes()
            let compromised = self.idealMode(value) == nil
            self.settled()
            self.compromised = compromised
            self.descriptionFailed = compromised
            if compromised, self.currentMode != nil {
                self.message = inPbP
                    ? "The monitor isn't offering 1720 x 1440. Turn PbP off and on in the monitor's own menu to get it."
                    : "macOS isn't offering 3440 x 1440. Turn PbP on and off in the monitor's own menu to get it back."
            }
        }
    }

    private func settled() {
        compromised = false
        guard let value = settling else { return }
        splitTask?.cancel()
        settling = nil
        lastSplit = value
        saved.inPbP = value == 0x200
    }

    private func cancelRevert() {
        revertTask?.cancel()
        revertIn = nil
        previousMode = nil
    }

    private func configure(_ mode: CGDisplayMode, _ option: CGConfigureOption) -> Bool {
        var config: CGDisplayConfigRef?
        guard let id = displayID, CGBeginDisplayConfiguration(&config) == .success else { return false }
        guard CGConfigureDisplayWithDisplayMode(config, id, mode, nil) == .success else {
            CGCancelDisplayConfiguration(config)
            return false
        }
        return CGCompleteDisplayConfiguration(config, option) == .success
    }

    /// Reverts by itself after 12 seconds unless confirmed, in case the picture is unusable.
    private func switchMode(_ mode: CGDisplayMode) {
        guard mode != currentMode else { return }
        settled() // a choice made by hand wins over the automatic one
        let before = previousMode ?? currentMode
        guard configure(mode, .forSession) else { message = "macOS refused that mode."; return }
        previousMode = before
        currentMode = mode
        revertTask?.cancel()
        revertTask = Task {
            for left in stride(from: 12, to: 0, by: -1) {
                revertIn = left
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            revertMode()
        }
    }

    func keepMode() {
        revertTask?.cancel()
        if let m = currentMode { _ = configure(m, .permanently) }
        revertIn = nil
        previousMode = nil
    }

    func revertMode() {
        revertTask?.cancel()
        if let m = previousMode { _ = configure(m, .permanently) }
        revertIn = nil
        previousMode = nil
        loadModes()
    }
}

/// System-wide shortcuts, all with Control-Option. Needs no permission.
@MainActor
enum HotKeys {
    enum Key: UInt32, CaseIterable {
        case brighter = 1, dimmer, aim, timer, hardware, zone1, zone2, zone3

        var code: Int {
            switch self {
            case .brighter: kVK_UpArrow
            case .dimmer: kVK_DownArrow
            case .aim: kVK_ANSI_A
            case .timer: kVK_ANSI_T
            case .hardware: kVK_ANSI_B
            case .zone1: kVK_ANSI_1
            case .zone2: kVK_ANSI_2
            case .zone3: kVK_ANSI_3
            }
        }

        var label: (keys: String, action: String) {
            switch self {
            case .brighter: ("⌃⌥↑", "Brighter")
            case .dimmer: ("⌃⌥↓", "Dimmer")
            case .aim: ("⌃⌥A", "Aim point")
            case .timer: ("⌃⌥T", "Timer")
            case .hardware: ("⌃⌥B", "Hardware status")
            case .zone1: ("⌃⌥1", "Window to zone 1")
            case .zone2: ("⌃⌥2", "Window to zone 2")
            case .zone3: ("⌃⌥3", "Window to zone 3")
            }
        }
    }

    static var handler: ((Key) -> Void)?
    private static var refs: [EventHotKeyRef] = []
    private static var installed = false

    static func registerAll() -> Bool {
        unregisterAll()
        if !installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &id)
                let raw = id.id
                MainActor.assumeIsolated { if let key = Key(rawValue: raw) { HotKeys.handler?(key) } }
                return noErr
            }, 1, &spec, nil, nil)
            installed = true
        }
        for key in Key.allCases {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x4C47_434E, id: key.rawValue)
            if RegisterEventHotKey(UInt32(key.code), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                refs.append(ref)
            }
        }
        return refs.count == Key.allCases.count
    }

    static func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
    }
}

/// CPU and memory use, sampled by the overlay.
@MainActor
final class HardwareSampler: ObservableObject {
    @Published var cpu = 0
    @Published var memory = 0
    private var last: (busy: UInt32, total: UInt32)?
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            MainActor.assumeIsolated { self.sample() }
        }
    }

    func stop() { timer?.invalidate(); timer = nil }

    func sample() {
        var load = host_cpu_load_info()
        var n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let a = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &n) }
        }
        if a == KERN_SUCCESS {
            let t = load.cpu_ticks // user, system, idle, nice
            let busy = t.0 &+ t.1 &+ t.3, total = busy &+ t.2
            if let last, total != last.total { cpu = Int((Double(busy &- last.busy) / Double(total &- last.total) * 100).rounded()) }
            last = (busy, total)
        }
        var vm = vm_statistics64()
        var m = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let b = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(m)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &m) }
        }
        if b == KERN_SUCCESS {
            let used = Double(vm.internal_page_count &- vm.purgeable_count &+ vm.wire_count &+ vm.compressor_page_count) * Double(sysconf(_SC_PAGESIZE))
            memory = Int((used / Double(ProcessInfo.processInfo.physicalMemory) * 100).rounded())
        }
    }
}
