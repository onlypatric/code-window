import AppKit
import Foundation
import LanguageClient
import Observation
import Syntax
import Workspace

/// A problem in an open file, at its current place in the text.
struct Problem: Identifiable, Equatable {
    enum Severity: Int { case error, warning, suggestion, hint }

    let id = UUID()
    var range: NSRange
    var severity: Severity
    var message: String
    var source: String
    /// Unused code is dimmed instead of underlined.
    var isUnused: Bool
    /// Nil for a linter's.
    var kind: ServerKind?
    /// Ready-made changes, for the text as it was at `revision`.
    var fixes: [LintMessage.Fix] = []
    var revision = 0
    var diagnostic: Diagnostic
}

/// The language servers of one window. It starts them when a file needs one,
/// tells them about edits, and keeps the problems they find.
@Observable
final class CodeIntelligence {
    /// Servers that a file needs but that aren't installed.
    private(set) var missing: Set<ServerKind> = []
    private(set) var isInstalling = false
    /// Servers switched off by hand, for as long as the window is open.
    private(set) var disabled: Set<ServerKind> = []
    /// The servers this window's files have asked for.
    private(set) var kinds: [ServerKind] = []
    /// Why installing or starting failed.
    var failure: String?
    /// Servers that haven't answered yet, such as while reading a big project.
    private(set) var loading: Set<ServerKind> = []

    @ObservationIgnored let folder: URL
    @ObservationIgnored private let environment: Task<[String: String], Never>
    @ObservationIgnored private var servers: [ServerKind: Slot] = [:]
    @ObservationIgnored private var files: [Document.ID: OpenFile] = [:]

    private final class Slot {
        var server: LanguageServer?
        var restarts = 0
        var stopTask: Task<Void, Never>?
        /// Tells a server that has ended from the one that replaced it.
        var generation = 0
    }

    private final class OpenFile {
        weak var document: Document?
        let kinds: [ServerKind]
        let language: String
        var url: URL
        var problems: [ServerKind: [Problem]] = [:]
        /// Goes up with every edit, to recognize answers that are too old.
        var revision = 0
        var checkTask: Task<Void, Never>?

        init(document: Document, kinds: [ServerKind], language: String) {
            self.document = document
            self.kinds = kinds
            self.language = language
            url = document.url
        }
    }

    init(folder: URL, environment: Task<[String: String], Never>) {
        self.folder = folder
        self.environment = environment
    }

    // MARK: Files

    /// Called once a file has been read.
    func didOpen(_ document: Document) {
        guard files[document.id] == nil, document.editor?.isHighlightable == true,
              let (kinds, language) = ServerKind.servers(forFile: document.name) else { return }
        let file = OpenFile(document: document, kinds: kinds, language: language)
        files[document.id] = file
        for kind in kinds {
            if let server = servers[kind]?.server {
                server.open(file.url, language: language, text: document.editor?.text ?? "")
            } else {
                start(kind)
            }
            servers[kind]?.stopTask?.cancel()
        }
        check(file, after: 0)
    }

    func didClose(_ document: Document) {
        guard let file = files.removeValue(forKey: document.id) else { return }
        file.checkTask?.cancel()
        for kind in file.kinds {
            servers[kind]?.server?.close(file.url)
            if !files.values.contains(where: { $0.kinds.contains(kind) }) { stopLater(kind) }
        }
    }

    /// Called before the editor's own line positions change.
    func didEdit(_ document: Document, _ edit: Edit) {
        guard let file = files[document.id] else { return }
        file.revision += 1
        for kind in file.kinds { servers[kind]?.server?.change(file.url, edit) }
        check(file, after: 300)
    }

    func didSave(_ document: Document) {
        guard let file = files[document.id] else { return }
        for kind in file.kinds { servers[kind]?.server?.save(file.url) }
        // An edit here can cause or solve problems in other files.
        for file in files.values { check(file, after: 100) }
    }

    func didShow(_ document: Document) {
        if let file = files[document.id] { check(file, after: 100) }
    }

    func filesDidChange(_ changes: FolderChanges) {
        let events = changes.files.filter { ServerKind.isWatched(($0.key as NSString).lastPathComponent) }
            .map { path, state -> (url: URL, event: LanguageServer.FileEvent) in
                (URL(filePath: path, directoryHint: .notDirectory), state == .created ? .created : state == .deleted ? .deleted : .changed)
            }
        guard !events.isEmpty else { return }
        for slot in servers.values { slot.server?.filesDidChange(events) }
        for file in files.values { check(file, after: 500) }
    }

    // MARK: Servers

    /// The programs behind the running servers.
    var processes: [ServerKind: Int32] {
        servers.compactMapValues { $0.server?.processID }
    }

    func setEnabled(_ isEnabled: Bool, for kind: ServerKind) {
        if isEnabled {
            disabled.remove(kind)
            if files.values.contains(where: { $0.kinds.contains(kind) }) { start(kind) }
        } else {
            disabled.insert(kind)
            let slot = servers.removeValue(forKey: kind)
            slot?.stopTask?.cancel()
            slot?.server?.stop()
            loading.remove(kind)
            for file in files.values where file.kinds.contains(kind) {
                file.problems[kind] = nil
                if let document = file.document { publish(file, in: document) }
            }
        }
    }

    private func start(_ kind: ServerKind) {
        if !kinds.contains(kind) { kinds.append(kind) }
        guard servers[kind] == nil, !disabled.contains(kind) else { return }
        let slot = Slot()
        servers[kind] = slot
        launch(kind, slot)
    }

    private func launch(_ kind: ServerKind, _ slot: Slot) {
        slot.generation += 1
        let generation = slot.generation
        loading.insert(kind)
        Task { [weak self, folder, environment] in
            let environment = await environment.value
            let tools = LanguageTools(environment: environment)
            guard let command = tools.command(for: kind, project: folder) else {
                self?.missing.insert(kind)
                self?.loading.remove(kind)
                self?.servers[kind] = nil
                return
            }
            let server = try? await LanguageServer.start(command, in: folder) { [weak self] event in
                Task { @MainActor in self?.receive(event, from: kind, generation: generation) }
            }
            guard let self, let server, servers[kind] === slot, slot.generation == generation else {
                server?.stop()
                self?.loading.remove(kind)
                return
            }
            slot.server = server
            for file in files.values where file.kinds.contains(kind) {
                server.open(file.url, language: file.language, text: file.document?.editor?.text ?? "")
                check(file, after: 0)
            }
        }
    }

    private func receive(_ event: LanguageServer.Event, from kind: ServerKind, generation: Int) {
        guard let slot = servers[kind], slot.generation == generation else { return }
        switch event {
        case .diagnostics(let url, let diagnostics):
            if let file = files.values.first(where: { $0.url == url }), slot.server?.supports("diagnostic") != true {
                show(diagnostics, from: kind, in: file)
            }
        case .shouldRefresh:
            for file in files.values where file.kinds.contains(kind) { check(file, after: 200) }
        case .closed:
            slot.server = nil
            // A server that keeps crashing isn't started for ever.
            guard slot.restarts < 3 else {
                loading.remove(kind)
                failure = String(localized: "\(kind.displayName) stopped working")
                return
            }
            slot.restarts += 1
            launch(kind, slot)
        }
    }

    /// Frees the memory a while after the last file of its kind is closed.
    private func stopLater(_ kind: ServerKind) {
        guard let slot = servers[kind] else { return }
        slot.stopTask?.cancel()
        slot.stopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            guard !Task.isCancelled else { return }
            self?.servers[kind] = nil
            slot.server?.stop()
        }
    }

    func restart() {
        let running = servers
        servers = [:]
        for slot in running.values { slot.server?.stop() }
        failure = nil
        missing = []
        for kind in Set(files.values.flatMap(\.kinds)) { start(kind) }
    }

    func stop() {
        let running = servers
        servers = [:]
        files = [:]
        for slot in running.values {
            slot.stopTask?.cancel()
            slot.server?.stop()
        }
    }

    func install() {
        guard !isInstalling, !missing.isEmpty else { return }
        isInstalling = true
        failure = nil
        let kinds = missing
        Task {
            let tools = LanguageTools(environment: await environment.value)
            do {
                // One installation covers several servers.
                for kind in [ServerKind.typescript, .ty] where !kinds.isDisjoint(with: kind == .ty ? [.ty, .ruff] : [.typescript, .html, .css, .json]) {
                    try await tools.install(for: kind)
                }
                missing = []
                for kind in Set(files.values.flatMap(\.kinds)) { start(kind) }
            } catch let error as LanguageTools.Missing {
                failure = error.program == "node" ? String(localized: "Node.js isn’t installed") : String(localized: "Python 3 isn’t installed")
            } catch let error as LanguageTools.InstallFailure {
                failure = error.details
            } catch {
                failure = error.localizedDescription
            }
            isInstalling = false
        }
    }

    /// The changes that keep JavaScript and TypeScript imports working when
    /// something moves. Ask before moving it.
    /// - Parameter sample: A code file that moves, which tells the server
    ///   which project is meant when none is open.
    func importUpdates(moving old: URL, to new: URL, sample: URL) async -> WorkspaceEdit? {
        start(.typescript)
        servers[.typescript]?.stopTask?.cancel()
        // Starting takes a moment. A missing server never arrives.
        for _ in 0..<200 where servers[.typescript] != nil && servers[.typescript]?.server == nil {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard let server = servers[.typescript]?.server else { return nil }
        let isAnyOpen = files.values.contains { $0.kinds.contains(.typescript) }
        if !isAnyOpen, let (_, language) = ServerKind.servers(forFile: sample.lastPathComponent),
           let text = try? String(contentsOf: sample, encoding: .utf8) {
            server.open(sample, language: language, text: text)
        }
        let edit = try? await server.willMove(old, to: new)
        if !isAnyOpen {
            server.close(sample)
            stopLater(.typescript)
        }
        return edit
    }

    // MARK: Problems

    /// Asks for the problems of a file, after a pause in typing.
    private func check(_ file: OpenFile, after delay: Int) {
        file.checkTask?.cancel()
        file.checkTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            guard let self, !Task.isCancelled else { return }
            await withTaskGroup(of: Void.self) { group in
                for kind in file.kinds {
                    guard let server = servers[kind]?.server else { continue }
                    let revision = file.revision, url = file.url
                    group.addTask { [weak self] in
                        guard let found = try? await server.diagnostics(url), !Task.isCancelled else { return }
                        await self?.received(found, from: kind, in: file, revision: revision)
                    }
                }
            }
        }
    }

    private func received(_ diagnostics: [Diagnostic], from kind: ServerKind, in file: OpenFile, revision: Int) {
        loading.remove(kind)
        // Edits since then moved everything. Another check is on its way.
        if file.revision == revision { show(diagnostics, from: kind, in: file) }
    }

    private func show(_ diagnostics: [Diagnostic], from kind: ServerKind, in file: OpenFile) {
        guard let document = file.document, let editor = document.editor else { return }
        loading.remove(kind)
        file.problems[kind] = diagnostics.map { diagnostic in
            let isUnused = diagnostic.tags?.contains(1) == true
            let severity: Problem.Severity = switch diagnostic.severity {
            case .error, nil: .error
            case .warning: .warning
            default: .hint
            }
            return Problem(
                range: editor.range(diagnostic.range), severity: severity, message: diagnostic.message,
                source: diagnostic.source ?? kind.displayName, isUnused: isUnused, kind: kind, diagnostic: diagnostic)
        }
        publish(file, in: document)
    }

    private func publish(_ file: OpenFile, in document: Document) {
        document.problems = (file.kinds.flatMap { file.problems[$0] ?? [] } + document.problems.filter { $0.kind == nil }).sorted { ($0.range.location, $0.severity.rawValue) < ($1.range.location, $1.severity.rawValue) }
        for editor in document.editors { editor.problemsDidChange() }
    }

    // MARK: Questions

    /// The server that knows a file best.
    private func mainServer(for document: Document) -> (server: LanguageServer, url: URL)? {
        guard let file = files[document.id], let kind = file.kinds.first, let server = servers[kind]?.server else { return nil }
        return (server, file.url)
    }

    func canAnswer(_ document: Document) -> Bool { mainServer(for: document) != nil }

    func completionTriggers(for document: Document) -> Set<Character> { mainServer(for: document)?.server.completionTriggers ?? [] }

    func completions(_ document: Document, at position: Position, trigger: Character?) async -> CompletionList? {
        guard let (server, url) = mainServer(for: document) else { return nil }
        return try? await server.completions(url, at: position, trigger: trigger)
    }

    func resolve(_ item: CompletionItem, in document: Document) async -> CompletionItem? {
        try? await mainServer(for: document)?.server.resolve(item)
    }

    func signature(_ document: Document, at position: Position) async -> Signature? {
        guard let (server, url) = mainServer(for: document) else { return nil }
        return try? await server.signature(url, at: position)
    }

    func hover(_ document: Document, at position: Position) async -> Hover? {
        guard let (server, url) = mainServer(for: document) else { return nil }
        return try? await server.hover(url, at: position)
    }

    func definition(_ document: Document, at position: Position) async -> [Location] {
        guard let (server, url) = mainServer(for: document) else { return [] }
        return (try? await server.definition(url, at: position)) ?? []
    }

    func references(_ document: Document, at position: Position) async -> [Location] {
        guard let (server, url) = mainServer(for: document) else { return [] }
        return (try? await server.references(url, at: position)) ?? []
    }

    func rename(_ document: Document, at position: Position, to name: String) async throws -> WorkspaceEdit? {
        guard let (server, url) = mainServer(for: document) else { return nil }
        return try await server.rename(url, at: position, to: name)
    }

    func symbols(in document: Document) async -> [Symbol] {
        guard let (server, url) = mainServer(for: document) else { return [] }
        return (try? await server.symbols(in: url)) ?? []
    }

    /// Symbols of the whole project, from every server that's running.
    func symbols(named query: String) async -> [Symbol] {
        var found: [Symbol] = []
        for kind in [ServerKind.typescript, .ty] {
            if let server = servers[kind]?.server { found += (try? await server.symbols(named: query)) ?? [] }
        }
        return found
    }

    /// Fixes for the problems at a place, with a way to get their edits.
    func fixes(_ document: Document, for problems: [Problem]) async -> [(title: String, edit: () async -> WorkspaceEdit?)] {
        guard let file = files[document.id] else { return [] }
        var result: [(title: String, edit: () async -> WorkspaceEdit?)] = []
        for kind in file.kinds {
            let own = problems.filter { $0.kind == kind }
            guard let server = servers[kind]?.server, let first = own.first else { continue }
            let actions = (try? await server.fixes(file.url, in: first.diagnostic.range, for: own.map(\.diagnostic))) ?? []
            for action in actions where !result.contains(where: { $0.title == action.title }) {
                result.append((action.title, { try? await server.edit(for: action) }))
            }
        }
        if let editor = document.editor {
            let text = editor.textView.string as NSString
            for problem in problems where NSMaxRange(problem.range) <= text.length {
                guard let name = problem.diagnostic.suggestedSpelling(of: text.substring(with: problem.range)) else { continue }
                let title = String(localized: "Change to “\(name)”")
                if result.contains(where: { $0.title == title }) { continue }
                let range = PositionRange(start: editor.position(problem.range.location), end: editor.position(NSMaxRange(problem.range)))
                result.append((title, { WorkspaceEdit(edits: [file.url: [Edit(range: range, newText: name)]]) }))
            }
        }
        return result
    }

    func format(_ document: Document, rules: EditingRules) async -> [Edit] {
        guard let file = files[document.id] else { return [] }
        for kind in file.kinds {
            guard let server = servers[kind]?.server, server.supports("documentFormatting") else { continue }
            return (try? await server.format(file.url, tabSize: rules.indentUnit == "\t" ? 4 : rules.indentUnit.count, usesSpaces: rules.indentUnit != "\t")) ?? []
        }
        return []
    }
}
