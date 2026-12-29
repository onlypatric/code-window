import AppKit
import SwiftTerm
import Workspace

/// SwiftTerm's view, with the app's colors and the usual right-click menu.
final class ShellView: LocalProcessTerminalView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Metal draws faster but keeps large buffers, so hidden terminals go
        // without. If Metal isn't available, SwiftTerm draws another way.
        try? setUseMetal(window != nil)
        if window != nil { applyColors() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    /// Called for a ⌘-click on something like `src/a.ts:3`.
    var openReference: ((FileReference) -> Void)?

    private var openedReference = ContinuousClock.Instant.now - .seconds(60)

    override func mouseUp(with event: NSEvent) {
        let found = event.modifierFlags.contains(.command) ? reference(at: convert(event.locationInWindow, from: nil)) : nil
        // Set first: SwiftTerm may ask to open the same click as a link.
        if found != nil { openedReference = .now }
        super.mouseUp(with: event)
        if let found { openReference?(found) }
    }

    /// A place in a file opens here, so SwiftTerm mustn't open it too.
    override func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        if .now - openedReference > .seconds(1) { super.requestOpenLink(source: source, request: request) }
    }

    private func reference(at point: NSPoint) -> FileReference? {
        // The cursor is exactly one cell.
        let cell = caretFrame.size
        guard cell.width > 0, cell.height > 0 else { return nil }
        let column = Int(point.x / cell.width), row = Int((bounds.height - point.y) / cell.height)
        guard let text = visibleRowsText(row..<row + 1).first else { return nil }
        return FileReference.find(in: text).first { NSLocationInRange(column, $0.range) }
    }

    /// Clicks land on SwiftTerm's drawing surface; send them to the terminal.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if let hit, hit !== self, NSStringFromClass(type(of: hit)).contains("Metal") { return self }
        return hit
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "Copy"), action: #selector(copy(_:)), keyEquivalent: "")
        menu.addItem(withTitle: String(localized: "Paste"), action: #selector(paste(_:)), keyEquivalent: "")
        menu.addItem(withTitle: String(localized: "Select All"), action: #selector(selectAll(_:)), keyEquivalent: "")
        for item in menu.items { item.target = self }
        return menu
    }

    // MARK: Colors

    /// SwiftTerm takes fixed colors, so they're set again whenever the
    /// appearance changes.
    private func applyColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            func fixed(_ color: NSColor) -> NSColor { color.usingColorSpace(.sRGB) ?? color }
            nativeForegroundColor = fixed(SyntaxTheme.text)
            nativeBackgroundColor = fixed(SyntaxTheme.background)
            caretColor = fixed(.controlAccentColor)
            selectedTextBackgroundColor = fixed(.selectedTextBackgroundColor)
        }
        installColors((isDark ? Self.darkColors : Self.lightColors).map { value in
            // SwiftTerm counts to 65535, and 0xFF * 257 is 0xFFFF.
            Color(red: UInt16(value >> 16 & 0xFF) * 257, green: UInt16(value >> 8 & 0xFF) * 257,
                  blue: UInt16(value & 0xFF) * 257)
        })
    }

    /// Black, red, green, yellow, blue, magenta, cyan and white, then the
    /// bright versions. All readable on the background they're made for.
    private static let lightColors = [
        0x1D1D1F, 0xB3261A, 0x2B7A2E, 0x7A5200, 0x0F5B9E, 0x9B2393, 0x26686F, 0x6E6E73,
        0x5D6C79, 0xC4362A, 0x33803A, 0x8A5E00, 0x1D6FBF, 0xAD3DA4, 0x2F7680, 0x48484A,
    ]
    private static let darkColors = [
        0x3A3A3C, 0xFF8170, 0x84C76A, 0xD9C97C, 0x6FA8FF, 0xFF7AB2, 0x78C2B3, 0xD1D1D6,
        0x8A99A6, 0xFF9C8F, 0xA0DB88, 0xEBDD9A, 0x94C0FF, 0xFFA1CB, 0x9ADBCF, 0xFFFFFF,
    ]
}
