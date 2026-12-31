import SwiftUI

struct AimPoint: View {
    static let styles = ["Cross", "Dot", "Circle"]
    let style: Int

    var body: some View {
        ZStack {
            switch style {
            case 1:
                Circle().fill(.red).frame(width: 7, height: 7)
            case 2:
                Circle().stroke(.red, lineWidth: 2).frame(width: 32, height: 32)
                Circle().fill(.red).frame(width: 4, height: 4)
            default:
                Rectangle().fill(.red).frame(width: 28, height: 2)
                Rectangle().fill(.red).frame(width: 2, height: 28)
            }
        }
        .frame(width: 60, height: 60)
    }
}

struct StatusOverlay: View {
    let showTimer: Bool, showHardware: Bool
    let start: Date
    let countdown: Int
    let alignment: Alignment
    @StateObject private var hardware = HardwareSampler()

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if showTimer {
                TimelineView(.periodic(from: start, by: 1)) { context in
                    Text(Self.clock(from: start, at: context.date, countdown: countdown)).font(.system(size: 20, weight: .semibold))
                }
            }
            if showHardware {
                Text("CPU \(hardware.cpu)%   RAM \(hardware.memory)%").font(.system(size: 13, weight: .medium))
            }
        }
        .monospacedDigit()
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .onAppear { if showHardware { hardware.start() } }
        .onDisappear { hardware.stop() }
    }

    static func clock(from start: Date, at now: Date, countdown: Int) -> String {
        let elapsed = max(0, Int(now.timeIntervalSince(start)))
        let s = countdown > 0 ? max(0, countdown * 60 - elapsed) : elapsed
        return String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}

struct ReminderView: View {
    var body: some View {
        Label("Time for a break. Look away from the screen for a moment.", systemImage: "cup.and.saucer")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .padding(14)
            .background(Theme.navy, in: RoundedRectangle(cornerRadius: 12))
    }
}
