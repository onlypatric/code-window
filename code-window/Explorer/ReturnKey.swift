import AppKit
import SwiftUI

/// Calls back for Return while a list behind this view has the keyboard. The
/// list's table takes the key before SwiftUI would see it.
struct ReturnKey: NSViewRepresentable {
    let action: () -> Bool

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) { view.action = action }

    final class Watcher: NSView {
        var action: (() -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === window, event.keyCode == 36 || event.keyCode == 76,
                      event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
                      let table = window?.firstResponder as? NSTableView,
                      table.convert(table.visibleRect, to: nil).intersects(convert(bounds, to: nil)),
                      action?() == true else { return event }
                return nil
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
