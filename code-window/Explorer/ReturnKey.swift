import AppKit
import SwiftUI

/// Calls back for Return, and for ⌘⌫, while a list behind this view has the
/// keyboard. The list's table takes the keys before SwiftUI would see them.
struct ReturnKey: NSViewRepresentable {
    let action: () -> Bool
    let trash: () -> Bool

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) {
        view.action = action
        view.trash = trash
    }

    final class Watcher: NSView {
        var action: (() -> Bool)?
        var trash: (() -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === window else { return event }
                let held = event.modifierFlags.intersection([.command, .option, .control, .shift])
                let isReturn = (event.keyCode == 36 || event.keyCode == 76) && held.isEmpty
                let isTrash = event.keyCode == 51 && held == .command
                guard isReturn || isTrash,
                      let table = window?.firstResponder as? NSTableView,
                      table.convert(table.visibleRect, to: nil).intersects(convert(bounds, to: nil)),
                      (isTrash ? trash : action)?() == true else { return event }
                return nil
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
