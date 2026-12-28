import AppKit
import Observation
import SwiftUI

/// One tab: a file or a terminal. Both are selected, moved and closed the
/// same way; only what they show differs.
enum Tab: Identifiable {
    case file(Document)
    case terminal(TerminalSession)

    var id: UUID {
        switch self {
        case .file(let document): document.id
        case .terminal(let session): session.id
        }
    }

    var document: Document? { if case .file(let document) = self { document } else { nil } }
    var terminal: TerminalSession? { if case .terminal(let session) = self { session } else { nil } }

    var name: String {
        switch self {
        case .file(let document): document.name
        case .terminal(let session): session.name
        }
    }

    /// The longer text shown when pointing at the tab.
    var detail: String {
        switch self {
        case .file(let document): document.url.path(percentEncoded: false)
        case .terminal(let session): session.displayPath
        }
    }

    /// The view that takes the keyboard, once there is one.
    private var keyView: NSView? {
        switch self {
        case .file(let document): document.editor?.textView
        case .terminal(let session): session.view
        }
    }

    /// Puts the keyboard in this tab. Returns false if it isn't on screen yet.
    func takeKeyboard() -> Bool {
        guard let view = keyView, let window = view.window else { return false }
        return window.makeFirstResponder(view)
    }

    /// One action of the find bar, which both kinds have.
    func find(_ action: NSTextFinder.Action) {
        // AppKit reads which action to do from the sender's tag.
        let sender = NSMenuItem()
        sender.tag = action.rawValue
        switch self {
        case .file(let document): document.editor?.textView.performTextFinderAction(sender)
        case .terminal(let session): session.view.performTextFinderAction(sender)
        }
    }
}

/// Shows an AppKit view that belongs to a tab. The tab keeps the view, so
/// this wraps it in a fresh container each time it appears.
struct TabContent: NSViewRepresentable {
    let view: NSView
    /// Called when the view is on screen and could take the keyboard.
    let onAppear: () -> Void

    func makeNSView(context: Context) -> NSView {
        let container = Container()
        container.onAppear = onAppear
        view.removeFromSuperview()
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {}

    private final class Container: NSView {
        var onAppear: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // After SwiftUI has finished placing the new view.
            Task { [weak self] in self?.onAppear?() }
        }
    }
}
