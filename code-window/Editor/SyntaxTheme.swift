import AppKit
import Syntax

/// Colors for code, in light and dark versions that switch by themselves.
enum SyntaxTheme {
    static let text = NSColor.textColor
    static let background = NSColor.textBackgroundColor
    static let currentLine = color(light: 0xF1F5FB, dark: 0x2A2C33)

    static func color(for kind: TokenKind) -> NSColor { colors[kind] ?? text }

    private static let colors: [TokenKind: NSColor] = [
        .comment: color(light: 0x5D6C79, dark: 0x8A99A6),
        .string: color(light: 0xB3261A, dark: 0xFF8170),
        .number: color(light: 0x1C00CF, dark: 0xD9C97C),
        .constant: color(light: 0x1C00CF, dark: 0xD9C97C),
        .keyword: color(light: 0x9B2393, dark: 0xFF7AB2),
        .function: color(light: 0x326D74, dark: 0x78C2B3),
        .type: color(light: 0x3900A0, dark: 0xD0A8FF),
        .tag: color(light: 0x9B2393, dark: 0xFF7AB2),
        .attribute: color(light: 0x7A5200, dark: 0xCC9768),
        .property: color(light: 0x0F5B9E, dark: 0x6BDFFF),
        .heading: color(light: 0x0F5B9E, dark: 0x6BDFFF),
        .link: color(light: 0x0E0EFF, dark: 0x6699FF),
    ]

    private static func color(light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        }
    }
}
