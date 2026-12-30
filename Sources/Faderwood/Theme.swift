import SwiftUI

/// How the app looks, as chosen in Settings.
struct Look: Codable, Equatable {
    var theme = Theme.Name.dark, accent = Accent.blue, tracks = Tracks.standard, size = Size.medium
    enum Accent: String, Codable, CaseIterable { case blue = "Blue", teal = "Teal", green = "Green", amber = "Amber", coral = "Coral", pink = "Pink", violet = "Violet", grey = "Grey"
        var hex: UInt32 { switch self { case .blue: 0x5AA9E6; case .teal: 0x45B8AC; case .green: 0x63C174; case .amber: 0xE0A63A; case .coral: 0xE8745F; case .pink: 0xE07AB0; case .violet: 0x9B8CF0; case .grey: 0xA9B0BA } } }
    enum Tracks: String, Codable, CaseIterable { case standard = "Standard", vivid = "Vivid", pastel = "Pastel", muted = "Muted" }
    enum Size: String, Codable, CaseIterable { case small = "Small", medium = "Medium", large = "Large"; var height: CGFloat { switch self { case .small: 54; case .medium: 68; case .large: 96 } } }
    /// A look saved by a newer version, or with something missing, keeps what it can.
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        theme = (try? c.decode(Theme.Name.self, forKey: .theme)) ?? .dark; accent = (try? c.decode(Accent.self, forKey: .accent)) ?? .blue
        tracks = (try? c.decode(Tracks.self, forKey: .tracks)) ?? .standard; size = (try? c.decode(Size.self, forKey: .size)) ?? .medium
    }
}

/// The only place colours, sizes and type are defined.
enum Theme {
    static func ns(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
    }
    enum Name: String, Codable, CaseIterable { case dark = "Dark", midnight = "Midnight", slate = "Slate", light = "Light" }
    struct Palette {
        var window, panel, raised, well, control, line, hairline, barLine, text, secondary, faint, playhead: NSColor
        var record = ns(0xF0524A), cycle = ns(0xE3B341), play = ns(0x63C174), mute = ns(0x5AA9E6), warning = ns(0xF2A33C)
    }
    static func palette(_ n: Name) -> Palette {
        switch n {
        case .dark: Palette(window: ns(0x232427), panel: ns(0x2B2C30), raised: ns(0x36383D), well: ns(0x1A1B1D), control: ns(0x4A4D54), line: ns(0, 0.45), hairline: ns(0xFFFFFF, 0.07), barLine: ns(0xFFFFFF, 0.13), text: ns(0xECEDEF), secondary: ns(0xA9ACB3), faint: ns(0x7F838B), playhead: ns(0xFFFFFF, 0.9))
        case .midnight: Palette(window: ns(0x0E0F12), panel: ns(0x15171B), raised: ns(0x20232A), well: ns(0x060708), control: ns(0x343943), line: ns(0, 0.6), hairline: ns(0xFFFFFF, 0.06), barLine: ns(0xFFFFFF, 0.12), text: ns(0xE6E8EC), secondary: ns(0x9CA1AC), faint: ns(0x737985), playhead: ns(0xFFFFFF, 0.9))
        case .slate: Palette(window: ns(0x43474D), panel: ns(0x4D5157), raised: ns(0x5B6067), well: ns(0x34373C), control: ns(0x70767F), line: ns(0, 0.35), hairline: ns(0xFFFFFF, 0.07), barLine: ns(0xFFFFFF, 0.15), text: ns(0xF5F6F7), secondary: ns(0xCDD1D6), faint: ns(0xADB2B9), playhead: ns(0xFFFFFF, 0.95), record: ns(0xFF6A61), cycle: ns(0xEFC25A), play: ns(0x79D48A), mute: ns(0x7FC0F2), warning: ns(0xFFB65A))
        case .light: Palette(window: ns(0xE8E9EB), panel: ns(0xF4F4F6), raised: ns(0xFFFFFF), well: ns(0xD3D5D9), control: ns(0xBFC3C9), line: ns(0, 0.16), hairline: ns(0, 0.06), barLine: ns(0, 0.15), text: ns(0x1D1E21), secondary: ns(0x50545B), faint: ns(0x6C7078), playhead: ns(0x111214, 0.85), record: ns(0xD4362D), cycle: ns(0xD09A1C), play: ns(0x2F9446), mute: ns(0x3C8FD4), warning: ns(0xB86A08))
        }
    }
    private(set) static var look = Look(), now = palette(.dark)
    private(set) static var accent = ns(Look.Accent.blue.hex), trackColors = colors(.standard)
    static func use(_ l: Look) {
        look = l; now = palette(l.theme); trackColors = colors(l.tracks); let c = ns(l.accent.hex)
        accent = l.theme == .light ? c.blended(withFraction: 0.32, of: .black)! : l.theme == .slate ? c.blended(withFraction: 0.18, of: .white)! : c
    }
    static var isLight: Bool { look.theme == .light }
    static var scheme: ColorScheme { isLight ? .light : .dark }
    static var appearance: NSAppearance? { NSAppearance(named: isLight ? .aqua : .darkAqua) }

    static var window: NSColor { now.window }; static var panel: NSColor { now.panel }; static var raised: NSColor { now.raised }; static var well: NSColor { now.well }; static var control: NSColor { now.control }
    static var line: NSColor { now.line }; static var hairline: NSColor { now.hairline }; static var barLine: NSColor { now.barLine }
    static var text: NSColor { now.text }; static var secondary: NSColor { now.secondary }; static var faint: NSColor { now.faint }
    static var record: NSColor { now.record }; static var cycle: NSColor { now.cycle }; static var play: NSColor { now.play }; static var solo: NSColor { now.cycle }; static var mute: NSColor { now.mute }; static var warning: NSColor { now.warning }
    static var playhead: NSColor { now.playhead }
    static let ink = ns(0x1A1B1D), paper = ns(0xF0F1F3)      // on bright and on dark coloured surfaces, whatever the theme
    static func colors(_ t: Look.Tracks) -> [NSColor] {
        [0x4FA3D9, 0x5DBB75, 0xD9A441, 0xC76BC9, 0xE0705F, 0x4DB8AC, 0x8C86E3, 0xA3B34C].map { hex -> NSColor in
            let c = ns(UInt32(hex)); let (s, b): (CGFloat, CGFloat) = switch t { case .standard: (1, 1); case .vivid: (1.32, 1.08); case .pastel: (0.58, 1.12); case .muted: (0.55, 0.82) }
            return NSColor(hue: c.hueComponent, saturation: min(c.saturationComponent * s, 1), brightness: min(c.brightnessComponent * b, 1), alpha: 1).usingColorSpace(.sRGB)!
        }
    }
    static func track(_ i: Int) -> NSColor { trackColors[((i % 8) + 8) % 8] }

    static let gap: CGFloat = 8, small: CGFloat = 4, pad: CGFloat = 12, radius: CGFloat = 5
    static var rowHeight: CGFloat { look.size.height }
    static let headerWidth: CGFloat = 268, laneHeight: CGFloat = 56, rulerHeight: CGFloat = 34, changesHeight: CGFloat = 18, movieHeight: CGFloat = 46, buttonHeight: CGFloat = 24

    static let body = Font.system(size: 12), strong = Font.system(size: 12, weight: .semibold), caption = Font.system(size: 11), title = Font.system(size: 13, weight: .semibold)
    static let display = Font.system(size: 20, weight: .medium).monospacedDigit(), value = Font.system(size: 11).monospacedDigit()
    static let nsCaption = NSFont.systemFont(ofSize: 11), nsStrong = NSFont.systemFont(ofSize: 11, weight: .semibold), nsValue = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
}
extension NSColor { var ui: Color { Color(nsColor: self) } }
