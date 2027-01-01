import CDDC
import CoreGraphics
import Foundation

let legionVendor: UInt16 = 0x30AE // "LEN"
let legionProduct: UInt16 = 0x68F6 // Legion 34W-2c

/// Serialises all traffic to the monitor: DDC/CI handles one conversation at a time.
final class DDCBus: @unchecked Sendable {
    private let queue = DispatchQueue(label: "legion.ddc", qos: .userInitiated)
    private var service: CFTypeRef?

    private func run<T>(_ body: @escaping () -> T) async -> T {
        await withCheckedContinuation { c in self.queue.async { c.resume(returning: body()) } }
    }

    /// Services go stale after unplugging or a mode change, so call this when displays change.
    func reconnect() async -> Bool {
        await run {
            self.service = ddc_open(legionVendor, legionProduct)
            return self.service != nil
        }
    }

    func read(_ code: VCP) async -> UInt16? {
        await run {
            guard let s = self.service else { return nil }
            var cur: UInt16 = 0, max: UInt16 = 0
            guard ddc_get(s, code.rawValue, &cur, &max) else { return nil }
            // The high byte of the input code is the second picture's source.
            return code == .input ? cur & 0xFF : cur
        }
    }

    /// Read-only facts outside the settings list, such as firmware version.
    func readInfo(_ code: UInt8) async -> UInt16? {
        await run {
            guard let s = self.service else { return nil }
            var cur: UInt16 = 0, max: UInt16 = 0
            return ddc_get(s, code, &cur, &max) ? cur : nil
        }
    }

    func useFullSize(_ on: Bool) async -> Bool {
        await run {
            // A new connection, because the old one may have died when the picture changed.
            guard let s = ddc_open(legionVendor, legionProduct) else { return false }
            return ddc_use_full_edid(s, on)
        }
    }

    func write(_ code: VCP, _ value: UInt16) async { await writeRaw(code.rawValue, value) }

    fileprivate func writeRaw(_ code: UInt8, _ value: UInt16) async {
        await run {
            guard let s = self.service else { return }
            _ = ddc_set(s, code, value)
        }
    }
}

extension DDCBus {
    func factoryReset() async { await writeRaw(0x04, 1) }
}

/// macOS's own per-display HDR switch (System Settings > Displays), through the private
/// MonitorPanel framework. Everything degrades to "unavailable" if Apple changes it.
@MainActor
enum SystemHDR {
    private static func display() -> NSObject? {
        guard dlopen("/System/Library/PrivateFrameworks/MonitorPanel.framework/MonitorPanel", RTLD_NOW) != nil,
              let cls = NSClassFromString("MPDisplayMgr") as? NSObject.Type else { return nil }
        let manager = cls.init()
        guard manager.responds(to: NSSelectorFromString("displays")),
              let displays = manager.value(forKey: "displays") as? [NSObject] else { return nil }
        return displays.first { d in
            guard d.responds(to: NSSelectorFromString("displayID")),
                  d.responds(to: NSSelectorFromString("hasHDRModes")),
                  d.responds(to: NSSelectorFromString("preferHDRModes")),
                  let id = d.value(forKey: "displayID") as? NSNumber else { return false }
            let cg = CGDirectDisplayID(truncating: id)
            return CGDisplayVendorNumber(cg) == UInt32(legionVendor) && CGDisplayModelNumber(cg) == UInt32(legionProduct)
        }
    }

    /// nil when the switch is unavailable.
    static var isOn: Bool? {
        guard let d = display(), (d.value(forKey: "hasHDRModes") as? Bool) == true else { return nil }
        return d.value(forKey: "preferHDRModes") as? Bool
    }

    static func set(_ on: Bool) {
        guard let d = display(), d.responds(to: NSSelectorFromString("setPreferHDRModes:")) else { return }
        d.setValue(on, forKey: "preferHDRModes")
    }
}
