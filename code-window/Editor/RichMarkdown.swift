import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers
import WebKit
import Workspace

/// A Markdown file shown and edited as a finished document. The text stays in
/// the document's own editor, which saves it as usual.
@Observable
final class RichMarkdown: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKURLSchemeHandler {
    static let scheme = "codewindow-md"

    private(set) var isInTable = false
    /// The address of the link being edited.
    var linkDraft: String?
    var search: String?

    @ObservationIgnored private(set) lazy var webView: WKWebView = makeWebView()
    @ObservationIgnored private weak var document: Document?
    /// The text as the page has it.
    @ObservationIgnored private var text: String?
    @ObservationIgnored private var isReady = false
    @ObservationIgnored private var lineToShow: Int?

    init(document: Document) {
        self.document = document
        super.init()
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(self, forURLScheme: Self.scheme)
        configuration.userContentController.add(WeakScriptHandler(self), name: "markdown")
        let view = UndoingWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.isInspectable = true
        if let folder = document?.url.deletingLastPathComponent(), var address = URLComponents(string: "\(Self.scheme)://doc") {
            // Under the file's own folder, so relative pictures are found.
            address.path = folder.path + "/.editor"
            if let url = address.url { view.load(URLRequest(url: url)) }
        }
        return view
    }

    // MARK: Text

    /// Shows the file's text, if it was changed somewhere else.
    func sync() {
        guard isReady, let editor = document?.source else { return }
        let now = editor.text.replacingOccurrences(of: "\r\n", with: "\n")
        guard now != text else { return }
        text = now
        run("editor.load(\(ComponentPreview.json(now)))")
        applySize()
        if let lineToShow { reveal(line: lineToShow) }
    }

    /// Puts what was typed in the page into the file's text.
    private func take(_ new: String) {
        guard let editor = document?.source, editor.textView.isEditable else { return }
        text = new
        let old = Array(editor.text.utf16)
        let now = Array((old.contains(13) ? new.replacingOccurrences(of: "\n", with: "\r\n") : new).utf16)
        var start = 0, end = 0
        while start < min(old.count, now.count), old[start] == now[start] { start += 1 }
        while end < min(old.count, now.count) - start, old[old.count - 1 - end] == now[now.count - 1 - end] { end += 1 }
        // Not through the middle of a character or a line break.
        func splits(_ index: Int, _ units: [UInt16]) -> Bool {
            index > 0 && index < units.count && (UTF16.isTrailSurrogate(units[index]) || units[index] == 10 && units[index - 1] == 13)
        }
        while start > 0, splits(start, old) || splits(start, now) { start -= 1 }
        while end > 0, splits(old.count - end, old) || splits(now.count - end, now) { end -= 1 }
        let replacement = String(decoding: now[start..<(now.count - end)], as: UTF16.self)
        guard old.count - end > start || !replacement.isEmpty else { return }
        editor.replace(NSRange(location: start, length: old.count - end - start), with: replacement, cursor: replacement.utf16.count)
    }

    // MARK: Commands

    func run(_ script: String) {
        webView.evaluateJavaScript("void " + script)
    }

    func applySize() {
        run("document.documentElement.style.setProperty('--size', '\(EditorSettings.shared.font.pointSize + 2)px')")
    }

    func reveal(line: Int) {
        lineToShow = isReady ? nil : line
        if isReady { run("editor.reveal(\(line))") }
    }

    func find(backwards: Bool = false) {
        guard let search, !search.isEmpty else { return }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.wraps = true
        webView.find(search, configuration: configuration) { if !$0.matchFound { NSSound.beep() } }
    }

    // MARK: Page

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        if body["ready"] != nil {
            isReady = true
            text = nil
            sync()
        } else if let new = body["change"] as? String {
            take(new)
        } else if let table = body["table"] as? Bool {
            isInTable = table
        } else if let link = body["link"] as? String {
            linkDraft = link
        } else if let target = body["open"] as? String {
            open(target)
        }
    }

    private func open(_ target: String) {
        if let url = URL(string: target), let scheme = url.scheme {
            if ["http", "https", "mailto"].contains(scheme.lowercased()) { NSWorkspace.shared.open(url) }
            return
        }
        let path = String(target.prefix { $0 != "#" }).removingPercentEncoding ?? target
        guard !path.isEmpty, let folder = document?.url.deletingLastPathComponent() else { return }
        let file = folder.appending(path: path, directoryHint: .notDirectory).standardizedFileURL
        if FileManager.default.fileExists(atPath: file.path) { document?.window?.open(file) } else { NSSound.beep() }
    }

    /// The page stays; anything else opens outside it.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.scheme == Self.scheme && action.navigationType == .other ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        var file = URL(filePath: url.path, directoryHint: .notDirectory)
        var data: Data?
        if file.lastPathComponent == ".editor" {
            data = MarkdownEditorPage.url.flatMap { try? Data(contentsOf: $0) }
            file = file.appendingPathExtension("html")
        } else if UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true {
            // Only pictures, whatever the page asks for.
            data = try? Data(contentsOf: file)
        }
        let type = file.lastPathComponent.hasSuffix(".html") ? "text/html; charset=utf-8"
            : UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        guard let data, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": type])
        else { return task.didFailWithError(URLError(.fileDoesNotExist)) }
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    func close() {
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
    }
}

/// The web view keeps its handlers, which would keep the model.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    private weak var model: RichMarkdown?

    init(_ model: RichMarkdown) { self.model = model }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        model?.userContentController(controller, didReceive: message)
    }
}

/// Edit ▸ Undo goes to the page, which keeps its own steps.
private final class UndoingWebView: WKWebView {
    @objc func undo(_ sender: Any?) { evaluateJavaScript("void editor.undo()") }
    @objc func redo(_ sender: Any?) { evaluateJavaScript("void editor.redo()") }
}

/// The page with its bar of things to insert.
struct RichMarkdownView: View {
    let model: WindowModel
    let document: Document
    let rich: RichMarkdown
    let id: Tab.ID
    @FocusState private var isSearching: Bool

    var body: some View {
        @Bindable var rich = rich
        VStack(spacing: 0) {
            bar
            Divider()
            if rich.linkDraft != nil {
                TextField("https://", text: Binding { rich.linkDraft ?? "" } set: { rich.linkDraft = $0 })
                    .textFieldStyle(.roundedBorder)
                    .padding(6)
                    .onSubmit { finishLink(rich.linkDraft ?? "") }
                    .onExitCommand { rich.linkDraft = nil }
            }
            if rich.search != nil {
                HStack {
                    TextField("Find", text: Binding { rich.search ?? "" } set: { rich.search = $0 })
                        .textFieldStyle(.roundedBorder)
                        .focused($isSearching)
                        .onSubmit { rich.find() }
                        .onExitCommand { rich.search = nil }
                        .onAppear { isSearching = true }
                    Button("Previous", systemImage: "chevron.up") { rich.find(backwards: true) }
                    Button("Next", systemImage: "chevron.down") { rich.find() }
                    Button("Done", systemImage: "xmark") { rich.search = nil }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .padding(6)
            }
            TabContent(view: rich.webView) { [weak model, id] in model?.tabDidAppear(id) }
        }
        .task(id: document.changeCount) { rich.sync() }
        .onChange(of: EditorSettings.shared.font.pointSize) { rich.applySize() }
    }

    private func finishLink(_ to: String) {
        rich.run("editor.setLink(\(ComponentPreview.json(to)))")
        rich.linkDraft = nil
    }

    private var bar: some View {
        HStack(spacing: 10) {
            Menu {
                Button("Text") { block("p") }
                ForEach(1..<5) { level in Button("Heading \(level)") { block("h\(level)") } }
            } label: {
                Image(systemName: "textformat.size")
            }
            .fixedSize()
            .help("Text or heading")
            format("Bold", "bold", "bold")
            format("Italic", "italic", "italic")
            format("Strikethrough", "strikethrough", "strikeThrough")
            format("Code", "chevron.left.forwardslash.chevron.right", "code")
            format("Link", "link", "link")
            Divider().frame(height: 14)
            insert("Bullet List", "list.bullet", "ul")
            insert("Numbered List", "list.number", "ol")
            insert("Checklist", "checklist", "task")
            insert("Quote", "text.quote", "quote")
            insert("Code Block", "curlybraces", "code")
            insert("Table", "tablecells", "table")
            insert("Divider", "minus", "hr")
            if rich.isInTable {
                Menu("Table") {
                    table("Add Row", "rowBelow")
                    table("Add Column", "columnAfter")
                    table("Delete Row", "deleteRow")
                    table("Delete Column", "deleteColumn")
                    Divider()
                    table("Align Left", "alignLeft")
                    table("Align Center", "alignCenter")
                    table("Align Right", "alignRight")
                }
                .fixedSize()
            }
            Spacer(minLength: 0)
            Button("Source", systemImage: "doc.plaintext") { model.toggleMarkdownSource() }
                .help("Show the Markdown (⇧⌘M)")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .menuStyle(.borderlessButton)
        .controlSize(.small)
        .padding(.horizontal, 10)
        .frame(height: 28)
    }

    private func block(_ kind: String) { rich.run("editor.setBlock('\(kind)')") }

    private func format(_ title: LocalizedStringKey, _ symbol: String, _ kind: String) -> some View {
        Button(title, systemImage: symbol) { rich.run("editor.format('\(kind)')") }.help(title)
    }

    private func insert(_ title: LocalizedStringKey, _ symbol: String, _ kind: String) -> some View {
        Button(title, systemImage: symbol) { block(kind) }.help(title)
    }

    private func table(_ title: LocalizedStringKey, _ action: String) -> some View {
        Button(title) { rich.run("editor.tableAction('\(action)')") }
    }
}
