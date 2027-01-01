import SwiftUI

struct AdvancedPage: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject var tools: ToolsModel

    var body: some View {
        HStack(alignment: .top, spacing: 48) {
            VStack(alignment: .leading, spacing: 32) {
                partition
                if let current = model.values[.pictureSplit] {
                    SettingBlock(title: "PiP/PbP", symbol: "pip", detail: "Show a second device, such as a console or another computer, in a small window or side by side. To split one Mac's screen, use Desktop Partition instead.") {
                        // No button to turn it on: the DDC command shows this Mac twice.
                        Text("Now: \(current == 0x200 ? "PbP" : current == 0x100 ? "PiP" : "Off")").font(.system(size: 13, weight: .semibold))
                        if current != 0 {
                            Button("Turn off") { model.setPictureSplit(0) }.buttonStyle(PillButton(primary: true)).disabled(model.applying)
                        }
                        Text("Turn it on with the buttons on the monitor. Legion Control then sets the right resolution by itself.")
                            .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                        if let mode = tools.currentMode {
                            Text("Resolution").font(.system(size: 13, weight: .medium))
                            ResolutionPicker(tools: tools, mode: mode, inPbP: current == 0x200).disabled(model.applying)
                        }
                    }
                }
                gaming
                shortcuts
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 32) {
                profiles
                schedule
                reminder
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var partition: some View {
        SettingBlock(title: "Desktop Partition", symbol: "rectangle.split.3x1", detail: "Choose a layout, then click a zone to send the window you used last there. Needs a broad macOS permission.") {
            Picker("Layout", selection: $tools.saved.partition) {
                ForEach(Partition.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 330)
            GeometryReader { g in
                ForEach(Array(tools.saved.partition.zones.enumerated()), id: \.offset) { i, zone in
                    Button { tools.snap(toZone: i) } label: {
                        Text("\(i + 1)").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.accentText)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Zone \(i + 1)")
                    .padding(3)
                    .frame(width: g.size.width * zone.w, height: g.size.height)
                    .offset(x: g.size.width * zone.x)
                }
            }
            .padding(4)
            .frame(width: 330, height: 138)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary, lineWidth: 2))
            Button("Two windows side by side") { tools.sideBySide() }.buttonStyle(PillButton())
        }
    }

    private var gaming: some View {
        SettingBlock(title: "Gaming Tools", symbol: "gamecontroller", detail: "Shown on top of other windows. Games that take over the whole screen may hide them.") {
            HStack(spacing: 18) {
                Toggle("Aim point", isOn: $tools.aimOn)
                Picker("Aim point type", selection: $tools.saved.aimStyle) {
                    ForEach(AimPoint.styles.indices, id: \.self) { Text(AimPoint.styles[$0]).tag($0) }
                }
                .labelsHidden().frame(width: 100)
                AimPoint(style: tools.saved.aimStyle).scaleEffect(0.7).frame(width: 34, height: 34)
            }
            HStack(spacing: 18) {
                Toggle("Timer", isOn: $tools.timerOn)
                Picker("Countdown", selection: $tools.saved.countdownMinutes) {
                    Text("Count up").tag(0)
                    ForEach([5, 10, 15, 30, 60], id: \.self) { Text("\($0) min countdown").tag($0) }
                }
                .labelsHidden().frame(width: 160)
            }
            Toggle("Hardware status (CPU and memory)", isOn: $tools.hardwareOn)
            Picker("Display position", selection: $tools.saved.corner) {
                Text("Upper left").tag(Corner.topLeft)
                Text("Upper right").tag(Corner.topRight)
                Text("Lower left").tag(Corner.bottomLeft)
                Text("Lower right").tag(Corner.bottomRight)
            }
            .frame(width: 250)
        }
    }

    private var shortcuts: some View {
        SettingBlock(title: "Shortcut Keys", symbol: "keyboard") {
            Toggle("Use shortcut keys in every app", isOn: $tools.saved.shortcutsOn)
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 5) {
                ForEach(HotKeys.Key.allCases, id: \.self) { key in
                    GridRow {
                        Text(key.label.keys).monospaced()
                        Text(key.label.action).foregroundStyle(.secondary)
                    }
                }
            }
            .font(.system(size: 12)).opacity(tools.saved.shortcutsOn ? 1 : 0.5)
        }
    }

    private var profiles: some View {
        SettingBlock(title: "User Profile Management", symbol: "person.crop.rectangle.stack", detail: "Save the current picture settings and apply them again later. HDR and input are not included.") {
            HStack {
                TextField("Profile name", text: $tools.newProfileName).textFieldStyle(.roundedBorder).frame(width: 150)
                    .onSubmit { tools.addProfile() }
                Button("Save") { tools.addProfile() }.buttonStyle(PillButton(primary: true))
                    .disabled(tools.newProfileName.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Import") { tools.importProfile() }.buttonStyle(PillButton())
            }
            ForEach(tools.saved.profiles) { p in
                HStack {
                    Text(p.name).lineLimit(1)
                    Spacer()
                    Button("Apply") { Task { await model.apply(p) } }.disabled(model.applying)
                    Button("Export") { tools.export(p) }
                    Button("Delete") { tools.delete(p) }
                }
                .font(.system(size: 12)).padding(10)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var schedule: some View {
        SettingBlock(title: "Task Scheduler", symbol: "calendar.badge.clock", detail: "Apply a profile at a set time every day, while the Mac is awake and Legion Control is open.") {
            Toggle("Use the schedule", isOn: $tools.saved.scheduleOn)
            if tools.saved.profiles.isEmpty {
                Text("Save a profile first.").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                HStack {
                    DatePicker("Time", selection: $tools.newSlotTime, displayedComponents: .hourAndMinute).labelsHidden()
                    Picker("Profile", selection: $tools.newSlotProfile) {
                        Text("Profile").tag(UUID?.none)
                        ForEach(tools.saved.profiles) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                    .labelsHidden().frame(width: 130)
                    Button("Add") { tools.addSlot() }.buttonStyle(PillButton()).disabled(tools.newSlotProfile == nil)
                }
            }
            ForEach(tools.saved.schedule) { slot in
                HStack {
                    Text(String(format: "%02d:%02d", slot.minuteOfDay / 60, slot.minuteOfDay % 60)).monospacedDigit()
                    Text(tools.saved.profiles.first { $0.id == slot.profileID }?.name ?? "")
                    Spacer()
                    Button("Delete") { tools.saved.schedule.removeAll { $0.id == slot.id } }
                }
                .font(.system(size: 12))
            }
        }
    }

    private var reminder: some View {
        SettingBlock(title: "Reminder", symbol: "cup.and.saucer", detail: "Remind you to take a break.") {
            HStack(spacing: 18) {
                Toggle("Remind me every", isOn: $tools.saved.reminderOn)
                Picker("Interval", selection: $tools.saved.reminderMinutes) {
                    ForEach([20, 30, 45, 60, 90, 120], id: \.self) { Text("\($0) min").tag($0) }
                }
                .labelsHidden().frame(width: 100)
            }
        }
    }
}
