import SwiftUI

/// The only place colours, sizes and type are defined.
enum Theme {
    static func ns(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
    }
    static let window = ns(0x232427), panel = ns(0x2B2C30), raised = ns(0x36383D), well = ns(0x1A1B1D), control = ns(0x4A4D54)
    static let line = ns(0x000000, 0.45), hairline = ns(0xFFFFFF, 0.07), barLine = ns(0xFFFFFF, 0.13)
    static let text = ns(0xECEDEF), secondary = ns(0xA9ACB3), faint = ns(0x7F838B)
    static let accent = ns(0x5AA9E6), record = ns(0xF0524A), cycle = ns(0xE3B341), play = ns(0x63C174), solo = ns(0xE3B341), mute = ns(0x5AA9E6), warning = ns(0xF2A33C)
    static let playhead = ns(0xFFFFFF, 0.9)
    static let trackColors = [0x4FA3D9, 0x5DBB75, 0xD9A441, 0xC76BC9, 0xE0705F, 0x4DB8AC, 0x8C86E3, 0xA3B34C].map { ns(UInt32($0)) }
    static func track(_ i: Int) -> NSColor { trackColors[((i % 8) + 8) % 8] }

    static let gap: CGFloat = 8, small: CGFloat = 4, pad: CGFloat = 12, radius: CGFloat = 5
    static let headerWidth: CGFloat = 268, rowHeight: CGFloat = 68, laneHeight: CGFloat = 56, rulerHeight: CGFloat = 34, changesHeight: CGFloat = 18, movieHeight: CGFloat = 46, buttonHeight: CGFloat = 24

    static let body = Font.system(size: 12), strong = Font.system(size: 12, weight: .semibold), caption = Font.system(size: 11), title = Font.system(size: 13, weight: .semibold)
    static let display = Font.system(size: 20, weight: .medium).monospacedDigit(), value = Font.system(size: 11).monospacedDigit()
    static let nsCaption = NSFont.systemFont(ofSize: 11), nsStrong = NSFont.systemFont(ofSize: 11, weight: .semibold), nsValue = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
}
extension NSColor { var ui: Color { Color(nsColor: self) } }
