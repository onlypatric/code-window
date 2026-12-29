import AppKit
import Syntax

/// Colors for code, in light and dark versions that switch by themselves.
enum SyntaxTheme {
    enum Name: String, CaseIterable, Identifiable {
        case system, soft, github, mono

        var id: Self { self }
        var title: String {
            switch self {
            case .system: "Xcode"
            case .soft: "Solarized"
            case .github: "GitHub"
            case .mono: "Quiet"
            }
        }
    }

    static var current = Name.system { didSet { build() } }

    private(set) static var text = NSColor.textColor
    private(set) static var background = NSColor.textBackgroundColor
    private(set) static var currentLine = color(0xF1F5FB, 0x2A2C33)

    static func color(for kind: TokenKind) -> NSColor { colors[kind] ?? text }

    private static var colors = palette(.system)

    private static func build() {
        colors = palette(current)
        switch current {
        case .system, .mono: (text, background, currentLine) = (.textColor, .textBackgroundColor, color(0xF1F5FB, 0x2A2C33))
        case .soft: (text, background, currentLine) = (color(0x586E75, 0x93A1A1), color(0xFDF6E3, 0x002B36), color(0xEEE8D5, 0x073642))
        case .github: (text, background, currentLine) = (color(0x1F2328, 0xE6EDF3), color(0xFFFFFF, 0x0D1117), color(0xF2F4F7, 0x161B22))
        }
    }

    /// In order: comment, string, number, keyword, function, type, attribute, property.
    private static func palette(_ name: Name) -> [TokenKind: NSColor] {
        let values: [(Int, Int)] = switch name {
        case .system: [(0x5D6C79, 0x8A99A6), (0xB3261A, 0xFF8170), (0x1C00CF, 0xD9C97C), (0x9B2393, 0xFF7AB2), (0x326D74, 0x78C2B3), (0x3900A0, 0xD0A8FF), (0x7A5200, 0xCC9768), (0x0F5B9E, 0x6BDFFF)]
        case .soft: [(0x93A1A1, 0x586E75), (0x2AA198, 0x2AA198), (0xD33682, 0xD33682), (0x859900, 0x859900), (0x268BD2, 0x268BD2), (0xB58900, 0xB58900), (0xCB4B16, 0xCB4B16), (0x6C71C4, 0x6C71C4)]
        case .github: [(0x59636E, 0x8B949E), (0x0A3069, 0xA5D6FF), (0x0550AE, 0x79C0FF), (0xCF222E, 0xFF7B72), (0x6639BA, 0xD2A8FF), (0x953800, 0xFFA657), (0x0550AE, 0x79C0FF), (0x116329, 0x7EE787)]
        case .mono: [(0x8E8E93, 0x6E6E73), (0x4A6B4A, 0xA8C7A8), (0x3A3A3C, 0xD1D1D6), (0x1D1D1F, 0xFFFFFF), (0x1D1D1F, 0xE5E5EA), (0x48484A, 0xC7C7CC), (0x636366, 0xAEAEB2), (0x48484A, 0xD1D1D6)]
        }
        let all = values.map { color($0.0, $0.1) }
        return [
            .comment: all[0], .string: all[1], .number: all[2], .constant: all[2], .keyword: all[3], .tag: all[3],
            .function: all[4], .type: all[5], .attribute: all[6], .property: all[7], .heading: all[7], .link: all[7],
        ]
    }

    private static func color(_ light: Int, _ dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        }
    }
}
