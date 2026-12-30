import AppKit
import GitClient
import Observation
import SwiftUI
import Workspace

/// One tab: a file, a terminal, or Git. All are selected, moved and closed
/// the same way; only what they show differs.
enum Tab: Identifiable {
    case file(Document)
    case mirror(FileMirror)
    case terminal(TerminalSession)
    case git(GitModel)
    case preview(PreviewModel)
    case running(RunningModel)
    case api(APIModel)
    case chat(ChatModel)

    var id: UUID {
        switch self {
        case .file(let document): document.id
        case .mirror(let mirror): mirror.id
        case .terminal(let session): session.id
        case .git(let model): model.id
        case .preview(let model): model.id
        case .running(let model): model.id
        case .api(let model): model.id
        case .chat(let model): model.id
        }
    }

    var document: Document? {
        switch self {
        case .file(let document): document
        case .mirror(let mirror): mirror.document
        default: nil
        }
    }
    var terminal: TerminalSession? { if case .terminal(let session) = self { session } else { nil } }

    var name: String {
        switch self {
        case .file(let document): document.name
        case .mirror(let mirror): mirror.document.name
        case .terminal(let session): session.name
        case .git: String(localized: "Git")
        case .preview(let model): model.name
        case .running: String(localized: "What’s Running")
        case .api(let model): model.name
        case .chat: String(localized: "Chat")
        }
    }

    /// The longer text shown when pointing at the tab.
    var detail: String {
        switch self {
        case .file(let document): document.url.path(percentEncoded: false)
        case .mirror(let mirror): mirror.document.url.path(percentEncoded: false)
        case .terminal(let session): session.displayPath
        case .git(let model): model.state.branch ?? ""
        case .preview(let model): model.file?.path(percentEncoded: false) ?? model.address
        case .running: ""
        case .api(let model): model.source
        case .chat(let model): model.session.model
        }
    }

    /// The view that takes the keyboard, once there is one.
    private var keyView: NSView? {
        switch self {
        case .file(let document): document.showsRichText ? document.richMarkdown(id).webView : document.source?.textView
        case .mirror(let mirror): mirror.document.showsRichText ? mirror.document.richMarkdown(id).webView : mirror.editor.textView
        case .terminal(let session): session.view
        case .git, .preview, .running, .api, .chat: nil
        }
    }

    /// Puts the keyboard in this tab. Returns false if it isn't on screen yet.
    func takeKeyboard() -> Bool {
        guard let view = keyView, let window = view.window else { return false }
        return window.makeFirstResponder(view)
    }

    /// One action of the find bar, which files and terminals have.
    func find(_ action: NSTextFinder.Action) {
        // AppKit reads which action to do from the sender's tag.
        let sender = NSMenuItem()
        sender.tag = action.rawValue
        switch self {
        case .file, .mirror:
            guard let document, document.showsRichText else {
                (keyView as? NSTextView)?.performTextFinderAction(sender)
                return
            }
            let rich = document.richMarkdown(id)
            switch action {
            case .showFindInterface, .showReplaceInterface: rich.search = rich.search ?? ""
            case .nextMatch: rich.find()
            case .previousMatch: rich.find(backwards: true)
            default: break
            }
        case .terminal(let session): session.view.performTextFinderAction(sender)
        case .git, .preview, .running, .api, .chat: break
        }
    }
}

/// A second view of an open file.
final class FileMirror: Identifiable {
    let id = UUID()
    let document: Document
    let editor: CodeEditor

    init(document: Document, editor: CodeEditor) {
        self.document = document
        self.editor = editor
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
