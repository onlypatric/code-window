import AppKit
import LanguageClient
import Observation
import UniformTypeIdentifiers
import WebKit
import Workspace

/// What the preview panel shows: one React component on its own, or a page.
@Observable
final class PreviewModel: NSObject {
    enum Mode: String, CaseIterable { case component, page }

    var isVisible = false
    var mode = Mode.component

    // MARK: Component

    private(set) var file: URL?
    /// Keeps showing this file while others are edited.
    var isPinned = false
    private(set) var names: [String] = []
    var selected = "" { didSet { if selected != oldValue { render() } } }
    private(set) var props: [String: [ComponentPreview.Prop]] = [:]
    private(set) var note: String?
    private(set) var errors: [ComponentPreview.Build.Message] = []
    private(set) var runtimeError: String?
    private(set) var log: [String] = []
    private(set) var isBuilding = false
    private(set) var needsBundler = false
    /// Drawing before the required props are known would only fail.
    @ObservationIgnored private var hasProps = false
    /// Nil is as wide as the panel.
    var width: CGFloat?
    /// Nil follows the Mac.
    var isDark: Bool? { didSet { applyAppearance() } }

    // MARK: Page

    var address = ""

    /// The values of each component's props that are set, as JSON.
    private var values: [String: [String: String]] = [:]
    /// Lets the panel find the project and its tools.
    @ObservationIgnored var project: (() -> (folder: URL, environment: Task<[String: String], Never>)?)?

    @ObservationIgnored private(set) lazy var webView: WKWebView = makeWebView()
    @ObservationIgnored private let files = PreviewFiles()
    @ObservationIgnored private var inputs: Set<String> = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    private let out = FileManager.default.temporaryDirectory.appending(path: "CodeWindowPreview-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(files, forURLScheme: PreviewFiles.scheme)
        configuration.userContentController.add(WeakHandler(self), name: "preview")
        configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isInspectable = true
        return view
    }

    private func applyAppearance() {
        webView.appearance = isDark.map { NSAppearance(named: $0 ? .darkAqua : .aqua)! }
        webView.evaluateJavaScript("document.documentElement.classList.toggle('dark', \(isDark == true))")
    }

    // MARK: Showing

    static func canPreview(_ url: URL) -> Bool { ["tsx", "jsx"].contains(url.pathExtension.lowercased()) }

    /// Follows the file being edited, unless one is pinned.
    func follow(_ url: URL?) {
        guard isVisible, mode == .component, !isPinned, let url, Self.canPreview(url), url != file else { return }
        show(url)
    }

    func show(_ url: URL) {
        mode = .component
        isVisible = true
        file = url
        (names, props, errors, runtimeError, note, log) = ([], [:], [], nil, nil, [])
        selected = ""
        hasProps = false
        rebuild()
    }

    /// Builds again after a change to a file the component uses, or to any
    /// file while the last build failed.
    func filesDidChange(_ paths: [String]) {
        guard isVisible else { return }
        if mode == .page {
            if webView.url?.scheme == "file" { webView.reload() }
            return
        }
        guard file != nil, !errors.isEmpty ? true : paths.contains(where: { inputs.contains($0) }) else { return }
        rebuild(after: .milliseconds(150))
    }

    func rebuild(after delay: Duration = .zero) {
        guard let file, let project = project?() else { return }
        task?.cancel()
        generation += 1
        let generation = generation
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
            let request = ComponentPreview.Request(
                project: project.folder.plainPath, file: file.plainPath, out: out.plainPath, esbuild: esbuild)
            do {
                let build = try await ComponentPreview.build(request, environment: environment)
                guard generation == self.generation else { return }
                errors = build.errors
                inputs = Set(build.inputs ?? []).union([file.plainPath])
                guard build.errors.isEmpty else { return }
                runtimeError = nil
                files.folders = [out] + (build.publicFolder.map { [URL(filePath: $0, directoryHint: .isDirectory)] } ?? [])
                webView.load(URLRequest(url: URL(string: "\(PreviewFiles.scheme)://app/index.html")!))
                // Reading the types takes longer than building, so it comes after.
                let found = try await ComponentPreview.props(request, environment: environment)
                guard generation == self.generation else { return }
                props = found.components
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

    private var key: String { "preview:\(file?.plainPath ?? ""):\(selected)" }

    /// The props of the selected component.
    var selectedProps: [ComponentPreview.Prop] { props[selected] ?? [] }

    /// What's set, starting with what was used last and what's required.
    private var current: [String: String] {
        if let set = values[key] { return set }
        if let saved = UserDefaults.standard.dictionary(forKey: key) as? [String: String] { return saved }
        return Dictionary(selectedProps.compactMap { prop in prop.value.map { (prop.name, $0) } }) { first, _ in first }
    }

    func value(of prop: ComponentPreview.Prop) -> String? { current[prop.name] }

    /// Sets a prop, or with nil leaves it out.
    func set(_ prop: ComponentPreview.Prop, to value: String?) {
        var set = current
        set[prop.name] = value
        values[key] = set
        UserDefaults.standard.set(set, forKey: key)
        render()
    }

    func resetProps() {
        values[key] = nil
        UserDefaults.standard.removeObject(forKey: key)
        render()
    }

    /// Draws the component again with the current values, without building.
    private func render() {
        guard hasProps, !names.isEmpty, !selected.isEmpty else { return }
        runtimeError = nil
        var set = current
        // Children and other contents are typed as plain text.
        for prop in selectedProps where prop.kind == .node {
            if let value = set[prop.name], !ComponentPreview.isValid(value) { set[prop.name] = ComponentPreview.json(value) }
        }
        let functions = selectedProps.filter { $0.kind == .function }.map { ComponentPreview.json($0.name) }
        webView.evaluateJavaScript("window.__preview.render(\(ComponentPreview.json(selected)), \(ComponentPreview.object(set)), [\(functions.joined(separator: ","))])")
        if isDark != nil { applyAppearance() }
    }

    fileprivate func receive(_ message: [String: Any]) {
        if let found = message["components"] as? [String] {
            names = found.sorted { ($0 != "default" ? 0 : 1, $0) < ($1 != "default" ? 0 : 1, $1) }
            if !names.contains(selected) { selected = names.first ?? "" }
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
        mode = .page
        isVisible = true
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        address = text
        if text.hasPrefix("/") {
            let url = URL(filePath: text)
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else if let url = URL(string: text.contains("://") ? text : "http://" + text) {
            webView.load(URLRequest(url: url))
        }
    }

    func close() {
        task?.cancel()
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
            guard file.isInside(folder), let data = try? Data(contentsOf: file) else { continue }
            let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            task.didReceive(URLResponse(url: url, mimeType: type, expectedContentLength: data.count, textEncodingName: "utf-8"))
            task.didReceive(data)
            task.didFinish()
            return
        }
        task.didFailWithError(URLError(.fileDoesNotExist))
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}
