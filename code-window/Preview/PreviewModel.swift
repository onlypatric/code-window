import AppKit
import LanguageClient
import Observation
import UniformTypeIdentifiers
import WebKit
import Workspace

/// What a preview shows.
struct PreviewTarget: Equatable {
    enum Kind: Equatable {
        case component(file: URL, ReactSource.Component)
        /// A dev server's address, or the path of an HTML file.
        case page(String)
    }

    var kind: Kind
    /// Filling the tab with the app's layouts around it, or small and centered.
    var isPage = false
    /// Values from the element that was clicked, as JSON.
    var props: [String: String] = [:]
}

/// One preview tab: a React component on its own, or a page.
@Observable
final class PreviewModel: NSObject, Identifiable {
    let id = UUID()
    private(set) var target: PreviewTarget

    private(set) var props: [ComponentPreview.Prop] = []
    private(set) var note: String?
    private(set) var errors: [ComponentPreview.Build.Message] = []
    private(set) var runtimeError: String?
    private(set) var log: [String] = []
    private(set) var isBuilding = false
    private(set) var needsBundler = false
    /// Values kept to look at again, or beside each other.
    private(set) var sets: [[String: String]] = []
    var comparesSets = false { didSet { render() } }
    /// Nil is as wide as the tab.
    var width: CGFloat?
    /// Nil follows the Mac.
    var isDark: Bool? { didSet { applyAppearance() } }
    var showsProps = true
    var address = ""

    /// Values changed here, as JSON. Nil for a prop left out on purpose.
    private var changes: [String: String?] = [:]
    /// Lets the preview find the project and its tools.
    @ObservationIgnored var project: (() -> (folder: URL, environment: Task<[String: String], Never>)?)?

    @ObservationIgnored private(set) lazy var webView: WKWebView = makeWebView()
    @ObservationIgnored private let files = PreviewFiles()
    @ObservationIgnored private var inputs: Set<String> = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    /// The name the page knows the component by.
    @ObservationIgnored private var exportName = ""
    @ObservationIgnored private var isReady = false
    /// Drawing before the required props are known would only fail.
    @ObservationIgnored private var hasProps = false

    private let out = FileManager.default.temporaryDirectory.appending(path: "CodeWindowPreview-\(UUID().uuidString)", directoryHint: .isDirectory)

    init(_ target: PreviewTarget) {
        self.target = target
        super.init()
        if case .page(let address) = target.kind { self.address = address }
        if !target.props.isEmpty { changes = target.props.mapValues { $0 } }
    }

    var name: String {
        switch target.kind {
        case .component(let file, let component): component.name ?? file.deletingPathExtension().lastPathComponent
        case .page(let address): address.hasPrefix("/") ? (address as NSString).lastPathComponent : address
        }
    }

    var file: URL? {
        if case .component(let file, _) = target.kind { file } else { nil }
    }

    /// Whether two targets would show the same thing.
    func shows(_ other: PreviewTarget) -> Bool { target.kind == other.kind }

    /// Takes new values or another layout for what's already shown.
    func update(_ new: PreviewTarget) {
        let isSame = new == target
        target = new
        if !new.props.isEmpty { changes = new.props.mapValues { $0 } }
        if isSame { render() } else { start() }
    }

    func setIsPage(_ isPage: Bool) {
        guard isPage != target.isPage else { return }
        target.isPage = isPage
        start()
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(files, forURLScheme: PreviewFiles.scheme)
        configuration.userContentController.add(WeakHandler(self), name: "preview")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isInspectable = true
        return view
    }

    private func applyAppearance() {
        webView.appearance = isDark.map { NSAppearance(named: $0 ? .darkAqua : .aqua)! }
        webView.evaluateJavaScript("document.documentElement.classList.toggle('dark', \(isDark == true))")
    }

    /// The web page's own program, which isn't counted as the app's.
    var webProcess: Int32? {
        let key = "_webProcessIdentifier"
        guard webView.responds(to: NSSelectorFromString(key)), let id = webView.value(forKey: key) as? Int32, id > 0 else { return nil }
        return id
    }

    // MARK: Showing

    static func canPreview(_ url: URL) -> Bool { ["tsx", "jsx"].contains(url.pathExtension.lowercased()) }

    func start() {
        switch target.kind {
        case .component: rebuild()
        case .page(let address): load(address)
        }
    }

    /// Builds again after a change to a file the component uses, or to any
    /// file while the last build failed.
    func filesDidChange(_ paths: [String]) {
        guard file != nil else {
            if Self.isMarkdown(address) { load(address) }
            else if webView.url?.scheme == "file" { webView.reload() }
            return
        }
        guard !errors.isEmpty || paths.contains(where: { inputs.contains($0) }) else { return }
        rebuild(after: .milliseconds(150))
    }

    func rebuild(after delay: Duration = .zero) {
        guard case .component(let file, let component) = target.kind, let project = project?() else { return }
        task?.cancel()
        generation += 1
        let generation = generation
        let isPage = target.isPage
        task = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            isBuilding = true
            defer { if generation == self.generation { isBuilding = false } }
            let environment = await project.environment.value
            guard let esbuild = bundler(for: project.folder, environment: environment) else {
                needsBundler = true
                return
            }
            needsBundler = false
            var request = ComponentPreview.Request(
                project: project.folder.plainPath, file: file.plainPath, out: out.plainPath, esbuild: esbuild)
            request.export = component.export
            request.local = component.name
            request.page = isPage
            exportName = component.export ?? "__preview_" + (component.name ?? "")
            do {
                let build = try await ComponentPreview.build(request, environment: environment)
                guard generation == self.generation else { return }
                errors = build.errors
                inputs = Set(build.inputs ?? []).union([file.plainPath])
                guard build.errors.isEmpty else { return }
                (runtimeError, isReady) = (nil, false)
                files.folders = [out] + (build.publicFolder.map { [URL(filePath: $0, directoryHint: .isDirectory)] } ?? [])
                webView.load(URLRequest(url: URL(string: "\(PreviewFiles.scheme)://app/index.html")!))
                // Reading the types takes longer than building, so it comes after.
                let found = try await ComponentPreview.props(request, environment: environment)
                guard generation == self.generation else { return }
                props = found.components[exportName] ?? []
                sets = UserDefaults.standard.array(forKey: setsKey) as? [[String: String]] ?? []
                note = found.note
                hasProps = true
                render()
            } catch {
                if generation == self.generation { errors = [.init(text: error.localizedDescription)] }
            }
        }
    }

    private func bundler(for folder: URL, environment: [String: String]) -> String? {
        let own = folder.appending(path: "node_modules/esbuild", directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: own.appending(path: "package.json").plainPath) { return own.plainPath }
        return LanguageTools(environment: environment).package("esbuild")?.plainPath
    }

    /// Downloads esbuild into the app's folder.
    func installBundler() {
        guard let project = project?() else { return }
        needsBundler = false
        isBuilding = true
        Task {
            do {
                try await LanguageTools(environment: await project.environment.value).install(packages: ["esbuild@0.28"])
                rebuild()
            } catch {
                isBuilding = false
                errors = [.init(text: String(localized: "esbuild couldn’t be installed. \(error.localizedDescription)"))]
            }
        }
    }

    // MARK: Props

    private var key: String { "preview:\(file?.plainPath ?? ""):\(exportName)" }

    /// What's set: what's required, then what was used last, then changes.
    private var current: [String: String] {
        var values = Dictionary(props.compactMap { prop in prop.value.map { (prop.name, $0) } }) { first, _ in first }
        // Values from a clicked element replace the remembered ones.
        if target.props.isEmpty, let saved = UserDefaults.standard.dictionary(forKey: key) as? [String: String] { values = saved }
        for (name, value) in changes { values[name] = value }
        return values
    }

    func value(of prop: ComponentPreview.Prop) -> String? { current[prop.name] }

    /// Sets a prop, or with nil leaves it out.
    func set(_ prop: ComponentPreview.Prop, to value: String?) {
        changes.updateValue(value, forKey: prop.name)
        UserDefaults.standard.set(current, forKey: key)
        render()
    }

    func resetProps() {
        (changes, target.props) = ([:], [:])
        UserDefaults.standard.removeObject(forKey: key)
        render()
    }

    /// Draws the component again with the current values, without building.
    private func render() {
        guard isReady, hasProps else { return }
        runtimeError = nil
        let functions = "[" + props.filter { $0.kind == .function }.map { ComponentPreview.json($0.name) }.joined(separator: ",") + "]"
        let name = ComponentPreview.json(exportName)
        if comparesSets, !sets.isEmpty {
            let all = sets.indices.map { "[\(ComponentPreview.json(label(of: $0))),\(object(sets[$0]))]" }.joined(separator: ",")
            webView.evaluateJavaScript("void window.__preview.compare(\(name), [\(all)], \(functions))")
        } else {
            webView.evaluateJavaScript("void window.__preview.render(\(name), \(object(current)), \(functions))")
        }
        if isDark != nil { applyAppearance() }
    }

    private func object(_ values: [String: String]) -> String {
        var set = values
        // Children and other contents are typed as plain text.
        for prop in props where prop.kind == .node {
            if let value = set[prop.name], !ComponentPreview.isValid(value) { set[prop.name] = ComponentPreview.json(value) }
        }
        return ComponentPreview.object(set)
    }

    // MARK: Saved sets

    private var setsKey: String { "previewSets:\(file?.plainPath ?? ""):\(exportName)" }

    /// What makes a set differ from the others.
    func label(of index: Int) -> String {
        let set = sets[index]
        let differing = props.map(\.name).filter { name in sets.contains { $0[name] != set[name] } }
        let parts = differing.compactMap { name in set[name].map { "\(name): \($0.trimmingCharacters(in: CharacterSet(charactersIn: "\"")))" } }
        return parts.isEmpty ? String(localized: "Set \(index + 1)") : String(parts.joined(separator: ", ").prefix(60))
    }

    func saveSet() {
        guard !sets.contains(current) else { return }
        sets.append(current)
        keepSets()
    }

    func useSet(_ index: Int) {
        let set = sets[index]
        changes = Dictionary(uniqueKeysWithValues: props.map { ($0.name, set[$0.name]) })
        UserDefaults.standard.set(current, forKey: key)
        comparesSets = false
    }

    func removeSet(_ index: Int) {
        sets.remove(at: index)
        keepSets()
    }

    private func keepSets() {
        UserDefaults.standard.set(sets, forKey: setsKey)
        if sets.isEmpty { comparesSets = false } else { render() }
    }

    fileprivate func receive(_ message: [String: Any]) {
        if message["components"] != nil {
            isReady = true
            render()
        } else if let line = message["log"] as? String {
            log.append(line)
            if log.count > 100 { log.removeFirst(log.count - 100) }
        } else if let error = message["error"] as? String {
            runtimeError = error
        }
    }

    func clearLog() { log = [] }

    // MARK: Page

    /// Shows a page: a dev server's, or an HTML file.
    func load(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        address = text
        target.kind = .page(text)
        if text.hasPrefix("/"), Self.isMarkdown(text) {
            showMarkdown(URL(filePath: text, directoryHint: .notDirectory))
        } else if text.hasPrefix("/") {
            let url = URL(filePath: text)
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else if let url = URL(string: text.contains("://") ? text : "http://" + text) {
            webView.load(URLRequest(url: url))
        }
    }

    static func isMarkdown(_ path: String) -> Bool {
        ["md", "markdown"].contains((path as NSString).pathExtension.lowercased())
    }

    private func showMarkdown(_ file: URL) {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return }
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try? Data(Markdown.page(text).utf8).write(to: out.appending(path: "index.html", directoryHint: .notDirectory))
        // Pictures beside the file are found by their relative paths.
        files.folders = [out, file.deletingLastPathComponent()]
        webView.load(URLRequest(url: URL(string: "\(PreviewFiles.scheme)://app/index.html")!))
    }

    func close() {
        task?.cancel()
        webView.stopLoading()
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        try? FileManager.default.removeItem(at: out)
    }
}

/// The web view keeps its handlers, which would keep the model.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    private weak var model: PreviewModel?

    init(_ model: PreviewModel) { self.model = model }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any] { model?.receive(body) }
    }
}

/// Serves the built component, and then the project's `public` folder, so
/// paths such as `/logo.png` work as they do in the app.
private final class PreviewFiles: NSObject, WKURLSchemeHandler {
    static let scheme = "codewindow-preview"
    var folders: [URL] = []

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = String(url.path.drop { $0 == "/" })
        for folder in folders {
            let file = folder.appending(path: path, directoryHint: .notDirectory).standardizedFileURL
            // Nothing outside these folders.
            guard file.isInside(folder.standardizedFileURL), let data = try? Data(contentsOf: file) else { continue }
            let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            // Every build has the same addresses, so nothing may be kept.
            let headers = ["Content-Type": type + "; charset=utf-8", "Content-Length": String(data.count), "Cache-Control": "no-store"]
            guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers) else { break }
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
            return
        }
        task.didFailWithError(URLError(.fileDoesNotExist))
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}
