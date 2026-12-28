import AppKit
import SwiftUI

/// A small window beside some text, for completions and information. It never
/// takes the keyboard from the editor.
final class FloatingPanel {
    private let panel: NSPanel
    private let host: NSHostingView<AnyView>

    init() {
        host = NSHostingView(rootView: AnyView(EmptyView()))
        host.sizingOptions = [.intrinsicContentSize]
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.contentView = host
    }

    var isVisible: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }

    /// Shows content below a place in a view, or above it if there's no room.
    func show(_ content: some View, at rect: NSRect, in view: NSView, prefersAbove: Bool = false) {
        guard let window = view.window else { return }
        host.rootView = AnyView(content
            .background(.regularMaterial, in: .rect(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.separator) })
        let size = host.fittingSize
        let place = window.convertToScreen(view.convert(rect, to: nil))
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? place
        let below = place.minY - size.height - 4, above = place.maxY + 4
        let fitsBelow = below >= screen.minY, fitsAbove = above + size.height <= screen.maxY
        let y = prefersAbove ? (fitsAbove ? above : below) : (fitsBelow || !fitsAbove ? below : above)
        let x = min(max(place.minX, screen.minX + 4), max(screen.minX + 4, screen.maxX - size.width - 4))
        panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
        panel.appearance = view.effectiveAppearance
        if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    func hide() {
        guard panel.isVisible || panel.parent != nil else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        host.rootView = AnyView(EmptyView())
    }
}
