/// VCP codes advertised by the Legion 34W-2c in its DDC/CI capability string.
enum VCP: UInt8, CaseIterable {
    case brightness = 0x10, contrast = 0x12, colourMode = 0x14
    case red = 0x16, green = 0x18, blue = 0x1A
    case input = 0x60, gamma = 0x72, aspect = 0x86, pictureSplit = 0xA5
    case responseTime = 0xE0, dynamicContrast = 0xEA, hdrMode = 0xEF, gameMode = 0xF9

    /// Tested on the real monitor: writes to these are ignored with macOS HDR on and work with it off.
    /// (Aspect was refused either way at 3440x1440, so it is not HDR that locks it.)
    static let ignoredInHDR: Set<VCP> = [
        .brightness, .contrast, .red, .green, .blue, .dynamicContrast, .gameMode,
    ]

    /// Changing one of these can change other settings, so everything is re-read afterwards.
    static let affectsOthers: Set<VCP> = [.colourMode, .gameMode, .hdrMode, .dynamicContrast]

    var title: String {
        switch self {
        case .brightness: "Brightness"
        case .contrast: "Contrast"
        case .colourMode: "Colour"
        case .red: "Red"
        case .green: "Green"
        case .blue: "Blue"
        case .input: "Input"
        case .gamma: "Gamma"
        case .aspect: "Aspect"
        case .pictureSplit: "PiP/PbP"
        case .responseTime: "Response time"
        case .dynamicContrast: "Dynamic contrast"
        case .hdrMode: "HDR picture"
        case .gameMode: "Game mode"
        }
    }

    var symbol: String {
        switch self {
        case .brightness: "sun.max"
        case .contrast: "circle.lefthalf.filled"
        case .colourMode: "camera.filters"
        case .red, .green, .blue: "slider.horizontal.3"
        case .input: "cable.connector"
        case .gamma: "point.topleft.down.to.point.bottomright.curvepath"
        case .aspect: "aspectratio"
        case .pictureSplit: "pip"
        case .responseTime: "speedometer"
        case .dynamicContrast: "circle.righthalf.filled"
        case .hdrMode: "sparkles.tv"
        case .gameMode: "gamecontroller"
        }
    }

    /// What a profile stores, in the order it must be sent: picture modes first, because
    /// they can overwrite the settings after them.
    static let profileOrder: [VCP] = [
        .gameMode, .colourMode, .gamma, .responseTime, .dynamicContrast,
        .brightness, .contrast, .red, .green, .blue,
    ]

    /// The values this monitor advertises. Names follow Lenovo's own tables for the same codes.
    var options: [(value: UInt16, name: String)] {
        switch self {
        case .colourMode:
            [(0x06, "Neutral"), (0x05, "Warm"), (0x08, "Cool"), (0x01, "sRGB"), (0x0F, "DCI-P3"), (0x0B, "Custom")]
        case .gamma:
            [(0x5000, "1.8"), (0x6400, "2.0"), (0x7800, "2.2"), (0x8C00, "2.4"), (0xA000, "2.6")]
        case .responseTime:
            [(0, "Off"), (3, "Level 1"), (4, "Level 2"), (5, "Level 3"), (6, "Level 4")]
        case .gameMode:
            [(10, "Standard"), (1, "FPS 1"), (2, "FPS 2"), (3, "Racing"), (4, "RTS"), (5, "Game 1"), (6, "Game 2")]
        case .hdrMode:
            [(0, "Off"), (1, "Auto"), (6, "HDR400"), (7, "Game"), (8, "Movie"), (9, "Photo")]
        case .aspect:
            [(2, "Full screen"), (5, "Original")]
        case .pictureSplit:
            [(0, "Off"), (0x100, "PiP"), (0x200, "PbP")]
        case .input:
            [(0x0F, "DisplayPort"), (0x11, "HDMI 1"), (0x12, "HDMI 2")]
        default:
            []
        }
    }
}
