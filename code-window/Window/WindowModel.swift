import AppKit
import Observation
import GitClient
import LanguageClient
import SwiftUI
import Syntax
import Workspace

/// The lists the sidebar can show.
enum SidebarSection: String, CaseIterable, Identifiable {
    case files, search, outline, problems, imports, review

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .files: "Files"
        case .search: "Search"
        case .outline: "Outline"
        case .problems: "Problems"
        case .imports: "Imports"
        case .review: "Review"
        }
    }

    var symbol: String {
        switch self {
        case .files: "folder"
        case .search: "magnifyingglass"
        case .outline: "list.bullet.indent"
        case .problems: "exclamationmark.triangle"
        case .imports: "point.3.connected.trianglepath.dotted"
        case .review: "checklist"
        }
    }

    /// Shown while the section has nothing in it.
    var emptyMessage: LocalizedStringResource {
        switch self {
        case .files: "No Folder Open"
        case .search: "Nothing to Search"
        case .outline: "No Symbols"
        case .problems: "No Problems"
        case .imports, .review: "No Folder Open"
        }
    }

    /// The number key that shows this section, with Control and Command.
    var shortcut: KeyEquivalent {
        switch self {
        case .files: "1"
        case .search: "2"
        case .problems: "3"
        case .imports: "4"
        case .review: "5"
        case .outline: "6"
        }
    }
}

/// What one window shows: a folder, its open files and its panels.
@Observable
final class WindowModel {
    /// Every open window, for saving on quit and applying settings.
    static var all: [WindowModel] { registry.allObjects }
    private static let registry = NSHashTable<WindowModel>.weakObjects()

    var sidebarSection = SidebarSection.files { didSet { redrawMarks() } }

    /// The strip beside the scroll bar shows search matches while searching.
    func redrawMarks() {
        for document in documents { document.editors.forEach { $0.view.marksDidChange() } }
    }
    var columnVisibility = NavigationSplitViewVisibility.automatic
    var isOpenQuicklyVisible = false
    /// What Open Quickly starts with, such as `:` for a line.
    @ObservationIgnored private(set) var openQuicklyText = ""

    func openQuickly(with text: String) {
        openQuicklyText = text
        isOpenQuicklyVisible = true
    }
    /// The commands to choose from, while the palette is open.
    var palette: [MenuCommand]?

    func showCommandPalette() {
        // Read now, while the editor still has the keyboard.
        palette = MenuCommand.all().filter { !$0.id.hasSuffix("/Command Palette…") }
    }

    /// A list to type in, of the folders opened before.
    func showRecentFolders() {
        let current = folder?.plainPath
        palette = RecentFolders.all.filter { $0.plainPath != current }.map { url in
            MenuCommand(id: (url.plainPath as NSString).abbreviatingWithTildeInPath, action: { [weak self] in self?.openProject?(url) })
        }
    }

    /// Files whose tabs were closed, the latest last.
    @ObservationIgnored private var closedFiles: [URL] = []

    /// Files looked at, the latest first.
    @ObservationIgnored private(set) var recentFiles: [URL] = []

    func remember(_ url: URL) {
        recentFiles = Array(([url] + recentFiles.filter { $0 != url }).prefix(12))
    }

    /// The file to scroll the explorer to.
    var revealed: URL?

    /// Shows a file where it is in the explorer.
    func reveal(_ url: URL) {
        guard let root, url.isInside(root.item.url) else { return NSSound.beep() }
        show(.files)
        Task {
            let row = await root.reveal(url) ?? url
            explorerSelection = [row]
            revealed = row
        }
    }

    /// Keeps the explorer on the file of the tab in front.
    func revealSelected() async {
        guard renaming == nil, let url = selectedDocument?.url, let root, let row = await root.reveal(url),
              // Another tab may have come forward meanwhile.
              selectedDocument?.url == url else { return }
        select(inExplorer: row)
        revealed = row
    }

    func closeOthers(than tab: Tab) {
        for other in pane(containing: tab.id)?.tabs ?? [] where other.id != tab.id { requestCloseIfSafe(other) }
    }

    func closeSaved(in tab: Tab) {
        for other in pane(containing: tab.id)?.tabs ?? [] where other.document != nil { requestCloseIfSafe(other) }
    }

    /// Closes it unless that would lose edits or stop a program.
    private func requestCloseIfSafe(_ tab: Tab) {
        if tab.document?.isDirty != true, tab.terminal?.isBusy != true { close(tab) }
    }

    /// Everything with unsaved edits, as when you go to another app.
    func saveOnLeaving() {
        for document in documents where document.isDirty { _ = save(document) }
    }

    // MARK: Replacing in the folder

    /// Replaces in files, given by their paths in the folder. Open ones change
    /// in the editor, where it can be undone.
    func replace(_ query: TextSearch.Query, with replacement: String, in paths: [String]) {
        guard let folder else { return }
        var failed: [String] = []
        for path in paths {
            let url = folder.appending(path: path, directoryHint: .notDirectory)
            if let document = documents.first(where: { $0.url == url }), let editor = document.editor, editor.textView.isEditable {
                let new = TextSearch.replacing(editor.text, query, with: replacement)
                guard new != editor.text else { continue }
                let wasClean = !document.isDirty
                let whole = PositionRange(start: editor.position(0), end: editor.position(editor.textView.characters.length))
                editor.apply([Edit(range: whole, newText: new)])
                if wasClean { _ = save(document) }
            } else {
                do {
                    guard let (text, encoding) = Document.Encoding.read(try Data(contentsOf: url)) else { continue }
                    let new = TextSearch.replacing(text, query, with: replacement)
                    guard new != text else { continue }
                    guard let data = encoding.data(new) else { failed.append(path); continue }
                    try data.write(to: url)
                } catch {
                    failed.append(path)
                }
            }
        }
        if !failed.isEmpty { errorMessage = String(localized: "Not replaced in \(failed.joined(separator: ", "))") }
        search.filesDidChange()
    }

    func reopenClosedTab() {
        while let url = closedFiles.popLast() {
            if !documents.contains(where: { $0.url == url }), FileManager.default.fileExists(atPath: url.plainPath) {
                return open(url)
            }
        }
        NSSound.beep()
    }

    /// A failure to show in an alert.
    var errorMessage: String?

    init() {
        let first = Pane()
        layout = .pane(first.id)
        panes = [first.id: first]
        activePaneID = first.id
        Self.registry.add(self)
    }

    let search = SearchModel()
    let run = RunModel()
    let imports = ImportsModel()
    let checker = ProjectChecker()
    /// The login shell's variables, read once when first needed.
    @ObservationIgnored private var shellEnvironment: Task<[String: String], Never>?

    func showSearch() {
        // Searching for what's selected saves typing it again.
        if let selection = selectedDocument?.editor?.selectedWord { search.query.text = selection }
        show(.search)
        search.focus()
    }

    /// The files worth searching, by path relative to the folder. Git knows
    /// what `.gitignore` leaves out; without it, only known clutter is skipped.
    func filePaths() async -> [String] {
        if let paths = await git?.fileNames() { return paths }
        guard let folder else { return [] }
        return await Self.readPaths(in: folder)
    }

    @concurrent
    private nonisolated static func readPaths(in folder: URL) async -> [String] { FileIndex.paths(in: folder) }

    /// The text of files with unsaved changes, by relative path.
    var unsavedTexts: [String: String] {
        guard let folder else { return [:] }
        let start = folder.plainPath.count + 1
        let pairs = documents.filter { $0.isDirty && $0.url.isInside(folder) }
            .compactMap { document in document.editor.map { (String(document.url.plainPath.dropFirst(start)), $0.text) } }
        return Dictionary(pairs, uniquingKeysWith: { $1 })
    }

    /// Switches the sidebar to a section, opening the sidebar if it's hidden.
    func show(_ section: SidebarSection) {
        sidebarSection = section
        columnVisibility = .all
    }

    // MARK: Folder

    private(set) var folder: URL?
    private(set) var root: FileNode?
    private(set) var isTrusted = false
    var isAskingForTrust = false

    var title: String {
        guard let folder else { return String(localized: "Code Window") }
        return remote.map { "\(folder.lastPathComponent) — \($0.project.host)" } ?? folder.lastPathComponent
    }

    /// Set when the folder is a copy of one on a server.
    private(set) var remote: RemoteModel?

    /// Shows a folder and follows its changes until the task is cancelled.
    func follow(_ url: URL?) async {
        guard let url else { return }
        let folder = url.resolvedFolder
        let root = FileNode(item: FileItem(url: folder, isDirectory: true))
        // One folder is quick to list, and then the tree is there at once.
        root.loadNow()
        LaunchTiming.mark("tree")
        self.folder = folder
        self.root = root
        remote = RemoteProject.of(folder).map { RemoteModel(project: $0, folder: folder) }
        isTrusted = TrustedFolders.contains(folder)
        if isTrusted { startGit() }
        // A preview can't put up an alert while its window is being made.
        isAskingForTrust = !isTrusted && ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1"

        UserDefaults.standard.set(folder.plainPath, forKey: "lastFolder")
        RecentFolders.add(folder)
        loadProjectFiles()
        if tabs.isEmpty { restoreSession() }

        // Listen first, so no change is missed while reading.
        let changes = FolderWatcher.changes(in: folder)
        root.isExpanded = true
        remote?.refresh()
        for await change in changes {
            if let remote {
                if !change.needRescan.isEmpty { remote.refresh() }
                let start = folder.plainPath + "/"
                remote.changedHere(change.files.keys.filter { $0.hasPrefix(start) }.map { String($0.dropFirst(start.count)) })
            }
            if change.files.keys.contains(where: { $0.contains("/.codewindow/") || $0.hasSuffix("/.editorconfig") }) { loadProjectFiles() }
            await root.refresh(after: change)
            git?.refresh()
            search.filesDidChange()
            imports.filesDidChange()
            checker.filesDidChange(change)
            for model in previews { model.filesDidChange(Array(change.files.keys)) }
            for case .api(let model) in tabs where change.files[model.source] != nil { Task { await load(model) } }
            if change.files.keys.contains(where: { $0.hasSuffix("/package.json") && !$0.contains("node_modules/") }) { loadPackageScripts() }
            intelligence?.filesDidChange(change)
            for document in documents where change.affects(document.url.deletingLastPathComponent()) {
                await document.refreshFromDisk()
            }
        }
    }

    // MARK: Settings

    /// What the project's `.codewindow` folder says.
    private(set) var projectPreferences = Preferences()
    /// Switched in the menu for this window, over what the project says.
    private var sessionPreferences = Preferences()
    @ObservationIgnored private var projectSnippets: [CodeSnippet] = []
    @ObservationIgnored private var userSnippets: [CodeSnippet] = []

    static var userSnippetsFile: URL { URL.applicationSupportDirectory.appending(path: "CodeWindow/snippets.json", directoryHint: .notDirectory) }

    /// For the window: yours, then the project's, then this window's.
    var preferences: Preferences {
        EditorSettings.defaults.merging(EditorSettings.shared.user).merging(projectPreferences).merging(sessionPreferences)
    }

    /// What the project says about one file, which beats how it looks already.
    /// `.editorconfig` speaks about kinds of files, so it has the last word.
    private func explicitPreferences(for file: URL) -> Preferences {
        let config = folder.map { EditorConfig.preferences(for: file, upTo: $0) } ?? Preferences()
        return projectPreferences.merging(config).merging(sessionPreferences)
    }

    func preferences(for file: URL) -> Preferences {
        EditorSettings.defaults.merging(EditorSettings.shared.user).merging(explicitPreferences(for: file))
    }

    private func loadProjectFiles() {
        guard let folder else { return }
        do {
            projectPreferences = try Preferences.project(at: folder) ?? Preferences()
        } catch {
            errorMessage = String(localized: ".codewindow/settings.json can’t be read. \(error.localizedDescription)")
        }
        func snippets(_ file: URL) -> [CodeSnippet] {
            (try? Data(contentsOf: file)).flatMap { try? CodeSnippet.parse($0) } ?? []
        }
        projectSnippets = snippets(Preferences.folder(of: folder).appending(path: "snippets.json", directoryHint: .notDirectory))
        userSnippets = snippets(Self.userSnippetsFile)
        applyPreferences()
    }

    func applyPreferences() {
        let preferences = preferences
        let hidden = preferences.showHidden == true ? [".git", ".DS_Store"] : FileItem.namesHiddenByDefault.union(preferences.hide ?? [])
        if root?.filter.hidden != hidden, let root {
            root.filter.hidden = hidden
            Task { await root.refreshAll() }
        }
        for document in documents { apply(to: document) }
    }

    func apply(to document: Document) {
        let preferences = preferences(for: document.url), explicit = explicitPreferences(for: document.url)
        for editor in document.editors { editor.apply(preferences, explicit: explicit) }
    }

    func themeDidChange() {
        for editor in documents.flatMap(\.editors) { editor.themeDidChange() }
    }

    /// A View menu switch. It's remembered, unless the project has its own say.
    func toggle(_ key: WritableKeyPath<Preferences, Bool?>) {
        let value = !(preferences[keyPath: key] ?? false)
        if projectPreferences[keyPath: key] == nil {
            sessionPreferences[keyPath: key] = nil
            EditorSettings.shared.user[keyPath: key] = value
        } else {
            sessionPreferences[keyPath: key] = value
            applyPreferences()
        }
    }

    /// The project's first, so they win over yours with the same prefix.
    func snippets(for language: SourceLanguage?) -> [CodeSnippet] {
        var names: Set<String> = language.map { [$0.rawValue] } ?? []
        if language == .tsx { names.formUnion(["typescriptreact", "javascriptreact", "typescript"]) }
        if language == .shell { names.insert("shellscript") }
        return (projectSnippets + userSnippets).filter { $0.scopes.isEmpty || !$0.scopes.isDisjoint(with: names) }
    }

    /// Opens a settings file of the project or yours, writing a first one.
    func openSettingsFile(_ name: String, ofProject: Bool) {
        guard let folder else { return NSSound.beep() }
        let file = ofProject ? Preferences.folder(of: folder).appending(path: name, directoryHint: .notDirectory) : Self.userSnippetsFile
        if !FileManager.default.fileExists(atPath: file.plainPath) {
            let start = name == "settings.json"
                ? "{\n  \"tabWidth\": 2,\n  \"insertSpaces\": true,\n  \"trimOnSave\": true,\n  \"wrap\": false,\n  \"hide\": []\n}\n"
                : "{\n  \"Log\": {\n    \"prefix\": \"log\",\n    \"scope\": \"javascript,typescript\",\n    \"body\": [\"console.log($1)\"]\n  }\n}\n"
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(start.utf8).write(to: file, options: .withoutOverwriting)
            } catch {
                errorMessage = error.localizedDescription
                return
            }
            loadProjectFiles()
        }
        open(file)
    }

    /// Lets go of everything, so a closed window uses no memory and its
    /// discarded edits aren't asked about when quitting.
    func windowDidClose() {
        saveSession()
        for session in tabs.compactMap(\.terminal) { session.terminate() }
        run.stop()
        checker.stop()
        for model in previews { model.close() }
        git?.stop()
        git = nil
        intelligence?.stop()
        intelligence = nil
        layout = .pane(activePaneID)
        panes = [activePaneID: Pane(id: activePaneID)]
        zoomedPaneID = nil
        drag = nil
        previewID = nil
        root = nil
        folder = nil
    }

    /// Something that needed a trusted folder, to do if the answer is yes.
    @ObservationIgnored private var waitingForTrust: (() -> Void)?

    func answerTrust(_ isTrusted: Bool) {
        let action = waitingForTrust
        waitingForTrust = nil
        guard isTrusted, let folder else { return }
        TrustedFolders.add(folder)
        self.isTrusted = true
        startGit()
        action?()
    }

    /// Does something that can run a project's code, asking first if needed.
    private func whenTrusted(_ action: @escaping () -> Void) {
        if folder == nil || isTrusted {
            action()
        } else {
            waitingForTrust = action
            isAskingForTrust = true
        }
    }

    // MARK: Session

    /// Remembers the open files and their arrangement. Terminals and Git
    /// start fresh, so they're left out.
    func saveSession() {
        guard let folder else { return }
        func part(_ tree: PaneTree<Pane.ID>) -> SavedSession.Part {
            switch tree {
            case .pane(let id):
                let documents = panes[id]?.tabs.compactMap(\.document) ?? []
                let files = documents.map {
                    SavedSession.File(path: $0.url.plainPath, line: max(0, $0.cursor.line - 1), column: max(0, $0.cursor.column - 1))
                }
                return .pane(files: files, selected: documents.firstIndex { $0.id == panes[id]?.selectedID }, isActive: id == activePaneID)
            case .split(let axis, let children, let fractions):
                return .split(isHorizontal: axis == .horizontal, parts: children.map(part), fractions: fractions)
            }
        }
        let layout = part(layout).keeping { _ in true }
        SavedSession.save(layout.map { SavedSession(layout: $0) }, for: folder)
    }

    private func restoreSession() {
        guard let folder, let saved = SavedSession.load(for: folder),
              let layout = saved.layout.keeping({ FileManager.default.fileExists(atPath: $0) })
        else { return }
        var restored: [Pane.ID: Pane] = [:]
        var active: Pane.ID?
        var documents: [Document] = []
        func tree(_ part: SavedSession.Part) -> PaneTree<Pane.ID> {
            switch part {
            case .pane(let files, let selected, let isActive):
                let pane = Pane()
                for file in files {
                    let document = makeDocument(URL(filePath: file.path, directoryHint: .notDirectory))
                    let position = Position(line: file.line, character: file.column)
                    document.show(.lines(PositionRange(start: position, end: position)))
                    pane.tabs.append(.file(document))
                    documents.append(document)
                }
                pane.selectedID = pane.tabs[min(selected ?? 0, pane.tabs.count - 1)].id
                restored[pane.id] = pane
                if isActive { active = pane.id }
                return .pane(pane.id)
            case .split(let isHorizontal, let parts, let fractions):
                return .split(isHorizontal ? .horizontal : .vertical, parts.map(tree), fractions)
            }
        }
        self.layout = tree(layout)
        panes = restored
        activePaneID = active ?? self.layout.ids[0]
        if let tab = activePane.selected { activate(tab) }
        for document in documents { Task { await document.load() } }
    }

    // MARK: Review

    /// Checks every file of the project, not only the open ones.
    func checkProject() {
        guard let folder, isTrusted, let shellEnvironment else { return }
        checker.check(folder: folder, environment: shellEnvironment) { [weak self] in await self?.filePaths() ?? [] }
    }

    /// What the project check found, without what's live for open files.
    var problemsElsewhere: [CheckedProblem] {
        guard let folder else { return [] }
        // A language server reports these files itself, and is newer.
        let live = Set(documents.filter { intelligence?.canAnswer($0) == true }.map { $0.url.plainPath })
        let linted = Set(documents.filter(\.isLinted).map { $0.url.plainPath })
        return checker.problems.filter { problem in
            // Linters have no server here, so theirs always show.
            let isServers = problem.code.hasPrefix("TS") || problem.path.hasSuffix(".py") || problem.path.hasSuffix(".pyi")
            if !isServers, !problem.code.hasPrefix("SC") { return !linted.contains(folder.plainPath + "/" + problem.path) }
            return !isServers || !live.contains(folder.plainPath + "/" + problem.path)
        }
    }

    /// What the program in the Run panel complained about.
    var runProblems: [RunProblems.Found] {
        guard let folder, let script = run.script else { return [] }
        return Array(RunProblems.parse(run.output, root: folder, directory: script.directory).prefix(50))
    }

    func open(_ problem: RunProblems.Found) {
        guard let folder else { return }
        let position = Position(line: max(0, problem.line - 1), character: max(0, problem.column - 1))
        open(folder.appending(path: problem.path, directoryHint: .notDirectory),
             showing: .lines(PositionRange(start: position, end: position)))
    }

    /// The worst problem of each file and of the folders above it.
    var problemMarks: [String: Problem.Severity] {
        guard let folder else { return [:] }
        var marks: [String: Problem.Severity] = [:]
        func add(_ path: String, _ severity: Problem.Severity) {
            var path = path
            while path.count > folder.plainPath.count {
                if marks[path] == .error { return }
                marks[path] = severity
                path = (path as NSString).deletingLastPathComponent
            }
        }
        for problem in problemsElsewhere {
            add(folder.plainPath + "/" + problem.path, problem.severity == .error ? .error : .warning)
        }
        for document in documents {
            for problem in document.problems where problem.severity == .error || problem.severity == .warning { add(document.url.plainPath, problem.severity) }
        }
        return marks
    }

    // MARK: For an assistant

    private func line(_ number: Int, of url: URL) -> String {
        let text = documents.first { $0.url == url }?.editor?.text ?? (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.indices.contains(number - 1) ? String(lines[number - 1]) : ""
    }

    func reportItem(_ problem: Problem, in document: Document) -> ProblemReport.Item {
        let position = document.editor?.position(problem.range.location)
        let line = (position?.line ?? 0) + 1
        return ProblemReport.Item(
            path: relativePath(of: document.url), line: line, column: (position?.character ?? 0) + 1,
            isError: problem.severity == .error, message: problem.message, code: problem.diagnostic.codeName,
            source: self.line(line, of: document.url))
    }

    func reportItem(_ problem: CheckedProblem) -> ProblemReport.Item {
        ProblemReport.Item(
            path: problem.path, line: problem.line, column: problem.column, isError: problem.severity == .error,
            message: problem.message, code: problem.code,
            source: folder.map { line(problem.line, of: $0.appending(path: problem.path, directoryHint: .notDirectory)) } ?? "")
    }

    func copyForAssistant(_ items: [ProblemReport.Item]) {
        guard !items.isEmpty else { return NSSound.beep() }
        copy(ProblemReport.text(for: items))
    }

    /// Every problem there is, errors and warnings.
    func copyAllProblems() {
        let open = documents.flatMap { document in
            document.problems.filter { $0.severity != .hint }.map { reportItem($0, in: document) }
        }
        // Enough for an assistant to start on, however broken the project is.
        let others = problemsElsewhere.sorted { $0.severity.rawValue < $1.severity.rawValue }.prefix(200).map { reportItem($0) }
        copyForAssistant(open + others)
    }

    func open(_ problem: CheckedProblem) {
        guard let folder else { return }
        let position = Position(line: problem.line - 1, character: problem.column - 1)
        open(folder.appending(path: problem.path, directoryHint: .notDirectory),
             showing: .lines(PositionRange(start: position, end: position)))
    }

    /// Copies where the cursor or selection is, as `src/a.ts:3-9`, to point an
    /// assistant or a person at it.
    func copyReference() {
        guard let document = selectedDocument, let textView = document.editor?.textView, let lines = document.editor?.lines
        else { return NSSound.beep() }
        let selection = textView.selectedRange()
        let first = lines.line(at: selection.location) + 1
        // A selection up to the start of a line doesn't include that line.
        let last = lines.line(at: max(selection.location, NSMaxRange(selection) - 1)) + 1
        let range = last > first ? "\(first)-\(last)" : "\(first)"
        copy(relativePath(of: document.url) + ":" + range)
    }

    func relativePath(of url: URL) -> String {
        guard let folder, url != folder, url.isInside(folder) else { return url.plainPath }
        return String(url.plainPath.dropFirst(folder.plainPath.count + 1))
    }

    // MARK: Finding your way

    /// Folder names for the tabs whose file name isn't enough.
    var tabHints: [String: String] {
        ProjectNavigation.hints(for: documents.map { relativePath(of: $0.url) })
    }

    /// The files that belong with the one in front.
    func relatedFiles() async -> [ProjectNavigation.Related] {
        guard let folder, let document = selectedDocument else { return [] }
        let paths = await filePaths()
        await imports.update(root: folder) { paths }
        return ProjectNavigation.related(to: relativePath(of: document.url), among: paths, graph: imports.graph)
    }

    /// The paths an assistant should read before changing this file.
    func copyRelated() {
        guard let document = selectedDocument else { return NSSound.beep() }
        let path = relativePath(of: document.url)
        Task {
            let related = await relatedFiles()
            var lines = [String(localized: "Working on \(path). Related files:")]
            for role in [ProjectNavigation.Related.Role.route, .subject, .test, .sibling, .importer, .imported, .readme] {
                let found = related.filter { $0.role == role }.map(\.path)
                if !found.isEmpty { lines.append("\(role.rawValue): " + found.joined(separator: ", ")) }
            }
            copy(lines.joined(separator: "\n") + "\n")
        }
    }

    /// The string the cursor is in, if it reads like an address.
    private var addressAtCursor: String? {
        guard let editor = selectedDocument?.editor, [.javascript, .typescript, .tsx].contains(selectedDocument?.language) else { return nil }
        let text = editor.textView.characters, cursor = editor.textView.selectedRange().location
        let line = text.lineRange(for: NSRange(location: cursor, length: 0))
        let code = text.substring(with: line)
        for match in code.matches(of: /(["'`])(\/[^"'`\s]*)\1/) {
            let start = code.utf16.distance(from: code.startIndex, to: match.range.lowerBound)
            let end = code.utf16.distance(from: code.startIndex, to: match.range.upperBound)
            if (start...end).contains(cursor - line.location) { return String(match.2) }
        }
        return nil
    }

    /// Opens the page or API route that an address in a string leads to.
    private func openRoute(_ address: String) async -> Bool {
        guard let folder else { return false }
        let paths = await filePaths()
        await imports.update(root: folder) { paths }
        guard let found = ProjectNavigation.file(serving: address, routes: imports.graph?.routes ?? []) else { return false }
        open(folder.appending(path: found, directoryHint: .notDirectory), showing: nil)
        return true
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // What has been looked at, with when the file had last changed by then.
    private var reviewed: [String: Date] = [:]

    func url(of file: FileChange) -> URL? { git?.url(of: file) }

    private static func modified(_ url: URL) -> Date {
        (try? FileManager.default.attributesOfItem(atPath: url.plainPath)[.modificationDate] as? Date) ?? .distantPast
    }

    // MARK: Reviewing since a point

    private var reviewMarkKey: String { "reviewMark:" + (folder?.plainPath ?? "") }
    /// The commit that was last marked as reviewed.
    private(set) var reviewMark: String?
    private var changedSinceMark: [FileChange] = []

    /// Compares with the marked commit, or with the last one again.
    var reviewsSinceMark: Bool {
        get { git?.reviewBase != nil }
        set {
            git?.reviewBase = newValue ? reviewMark : nil
            Task { await updateReview() }
        }
    }

    /// Everything up to now has been looked at. Later commits, such as an
    /// agent's, stay in the list until this is chosen again.
    func markReviewed() {
        guard let head = git?.state.head else { return NSSound.beep() }
        reviewMark = head
        UserDefaults.standard.set(head, forKey: reviewMarkKey)
        reviewed = [:]
        reviewsSinceMark = true
    }

    func loadReviewMark() {
        reviewMark = UserDefaults.standard.string(forKey: reviewMarkKey)
    }

    func updateReview() async {
        guard let git, let base = git.reviewBase else { return changedSinceMark = [] }
        guard let found = await git.changes(since: base) else {
            // The commit is gone, as after history was rewritten.
            git.reviewBase = nil
            return
        }
        let listed = Set(found.map(\.path))
        changedSinceMark = found + git.state.changes.filter { $0.kind == .new && !listed.contains($0.path) }
    }

    /// The changed files, the last one written first.
    var filesToReview: [FileChange] {
        guard let git else { return [] }
        return (git.reviewBase == nil ? git.state.changes : changedSinceMark).map { ($0, Self.modified(git.url(of: $0))) }
            .sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// A file that changes again has to be looked at again.
    func isReviewed(_ file: FileChange) -> Bool {
        guard let url = url(of: file), let seen = reviewed[file.path] else { return false }
        return seen == Self.modified(url)
    }

    func setReviewed(_ file: FileChange, _ isReviewed: Bool) {
        reviewed[file.path] = isReviewed ? url(of: file).map(Self.modified) : nil
    }

    /// Opens a changed file at its first change.
    func review(_ file: FileChange) {
        guard let url = url(of: file) else { return }
        // There's nothing left to open, only to read in the Git tab.
        guard file.kind != .deleted else { return openGit() }
        setReviewed(file, true)
        open(url, asPreview: true)
        documents.first { $0.url == url }?.showFirstChange()
    }

    /// How many errors each file has, by full path.
    var errorCounts: [String: Int] {
        var counts: [String: Int] = [:]
        for problem in problemsElsewhere where problem.severity == .error {
            if let folder { counts[folder.plainPath + "/" + problem.path, default: 0] += 1 }
        }
        for document in documents {
            let count = document.problems.count { $0.severity == .error }
            if count > 0 { counts[document.url.plainPath] = count }
        }
        return counts
    }

    /// Opens a place that a program's output or an assistant named.
    func open(_ reference: FileReference, from directory: URL?) {
        var path = reference.path
        if path.hasPrefix("@"), !path.hasPrefix("@/") { path.removeFirst() }
        // A program may name files from its own folder or from the project's.
        let candidates = path.hasPrefix("/")
            ? [URL(filePath: path, directoryHint: .notDirectory)]
            : [directory, folder].compactMap { $0?.appending(path: path, directoryHint: .notDirectory).standardizedFileURL }
        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.plainPath) }) else { return NSSound.beep() }
        let position = Position(line: max(0, reference.line - 1), character: max(0, reference.column - 1))
        open(url, showing: .lines(PositionRange(start: position, end: position)))
        selected.map(activate)
    }

    /// Moves the cursor to the next or previous block of changed lines.
    func goToChange(forward: Bool) {
        guard let document = selectedDocument, let editor = document.editor, !document.changes.isEmpty
        else { return NSSound.beep() }
        let current = editor.lines.line(at: editor.textView.selectedRange().location)
        let starts = document.changes.starts
        guard let line = forward ? starts.first(where: { $0 > current }) ?? starts.first
                                 : starts.last(where: { $0 < current }) ?? starts.last else { return }
        let position = Position(line: min(line, editor.lines.count - 1), character: 0)
        document.show(.lines(PositionRange(start: position, end: position)))
    }

    // MARK: Git

    /// Runs the language servers, once the folder is trusted.
    private(set) var intelligence: CodeIntelligence?
    /// Follows the folder's repository, once the folder is trusted.
    private(set) var git: GitModel?

    // MARK: Markdown

    var isMarkdownSelected: Bool { selectedDocument?.language == .markdown && selectedDocument?.state == .ready }

    /// Between the finished document and its Markdown.
    func toggleMarkdownSource() {
        guard isMarkdownSelected, let document = selectedDocument else { return NSSound.beep() }
        document.showsSource.toggle()
        // Once the other view is on screen.
        Task { selected.map(activate) }
    }

    /// The headings, which stand in for symbols.
    private func headings(of document: Document) -> [Symbol] {
        var found: [Symbol] = []
        var levels: [Int] = []
        var fenced = false
        let lines = (document.source?.text ?? "").split(separator: "\n", omittingEmptySubsequences: false)
        for (number, line) in lines.enumerated() {
            if line.hasPrefix("```") || line.hasPrefix("~~~") { fenced.toggle() }
            let marks = line.prefix { $0 == "#" }.count
            guard !fenced, (1...6).contains(marks), line.dropFirst(marks).first == " " else { continue }
            levels.removeAll { $0 >= marks }
            let name = line.dropFirst(marks).trimmingCharacters(in: CharacterSet(charactersIn: " #\r*`"))
            let start = Position(line: number, character: 0)
            // A section runs to the next heading as high as this one.
            let end = lines[(number + 1)...].firstIndex { next in
                let other = next.prefix { $0 == "#" }.count
                return (1...marks).contains(other) && next.dropFirst(other).first == " "
            } ?? lines.count
            var symbol = Symbol(name: name, kind: 15, range: PositionRange(start: start, end: start), depth: levels.count)
            symbol.extent = PositionRange(start: start, end: Position(line: end - 1, character: 0))
            found.append(symbol)
            levels.append(marks)
        }
        return found
    }

    // MARK: Outline

    /// Shows a file or folder of the project in the explorer.
    func reveal(_ path: String) {
        guard let folder else { return }
        sidebarSection = .files
        columnVisibility = .automatic
        Task {
            var node = root
            for part in path.split(separator: "/").map(String.init) {
                if node?.children == nil { await node?.load() }
                node?.isExpanded = true
                node = node?.children?.first { $0.item.name == part }
            }
            explorerSelection = [node?.item.url ?? folder.appending(path: path)]
        }
    }

    /// Reads a file's symbols, waiting a little for a server that's starting.
    func loadSymbols(of document: Document) async {
        if document.language == .markdown { return document.symbols = headings(of: document) }
        for attempt in 0..<8 {
            try? await Task.sleep(for: .milliseconds(attempt == 0 ? 250 : 1000))
            if Task.isCancelled { return }
            guard let found = await intelligence?.symbols(in: document), !Task.isCancelled else { continue }
            if !found.isEmpty || attempt > 2 {
                document.symbols = found
                return
            }
        }
    }

    func go(to symbol: Symbol, in document: Document) {
        go(to: Location(url: document.url, range: symbol.range))
    }

    // MARK: Web

    private(set) var packageScripts: [PackageScripts] = []

    /// Reads the scripts of the project's `package.json` files.
    func loadPackageScripts() {
        guard let folder else { return }
        Task {
            let paths = await filePaths().filter { ($0 as NSString).lastPathComponent == "package.json" && !$0.contains("node_modules/") }
            let folders = paths.sorted { ($0.count, $0) < ($1.count, $1) }.prefix(12).map { path in
                let part = (path as NSString).deletingLastPathComponent
                return part.isEmpty ? folder : folder.appending(path: part, directoryHint: .isDirectory)
            }
            packageScripts = folders.compactMap { PackageScripts.read($0, project: folder) }
        }
    }

    /// Scripts run in a terminal, where servers can stay and be stopped.
    func run(_ script: PackageScripts.Script, of package: PackageScripts) {
        guard saveAll() else { return }
        newTerminal(in: package.folder, running: package.command(for: script))
    }

    // MARK: Previews

    private var previews: [PreviewModel] { tabs.compactMap { if case .preview(let model) = $0 { model } else { nil } } }

    /// What "Preview This" would show at a place in a file, the cursor if none
    /// is given.
    func previewTarget(in document: Document, at location: Int? = nil) -> ReactSource.Target? {
        guard let editor = document.editor, PreviewModel.canPreview(document.url) else { return nil }
        return ReactSource.target(at: location ?? editor.textView.selectedRange().location, in: editor.text)
    }

    var canPreview: Bool {
        guard let document = selectedDocument, document.state == .ready else { return false }
        return document.url.pathExtension.lowercased() == "html" || PreviewModel.canPreview(document.url) || isSchema(document)
    }

    func isSchema(_ document: Document) -> Bool {
        ["json", "yaml", "yml"].contains(document.url.pathExtension.lowercased())
            && OpenAPI.isSchema(document.editor?.text ?? "")
    }

    // MARK: Agent

    /// A terminal beside what you're reading, running your coding agent, with
    /// everything saved so it sees what you see.
    func newAgentTerminal() {
        whenTrusted { [self] in
            saveOnLeaving()
            let session = TerminalSession(directory: folder ?? .homeDirectory)
            session.savesOnFocus = true
            session.view.openReference = { [weak self, weak session] in self?.open($0, from: session?.directory) }
            session.onExit = { [weak self, weak session] in
                if let self, let session, let tab = tab(for: session.id) { close(tab) }
            }
            session.onEdit = { [weak self] in self?.open($0, mayBeNew: true) }
            let tab = Tab.terminal(session)
            openBeside(tab, source: selectedID)
            activate(tab)
            let command = UserDefaults.standard.string(forKey: "agentCommand") ?? ""
            session.run(command.isEmpty ? "claude" : command)
        }
    }

    // MARK: Chat

    /// Goes to this window's chat, or starts one beside what you're reading.
    var lastFile: Document? { lastFileID.flatMap { tab(for: $0) }?.document }

    func openChat() {
        if let existing = tabs.first(where: { if case .chat = $0 { true } else { false } }) { return show(existing) }
        openBeside(.chat(ChatModel(folder: folder)), source: selectedID)
    }

    /// The login shell's variables, for tools that run without a tab.
    func loginEnvironment() async -> [String: String] {
        await shellEnvironment?.value ?? ProcessInfo.processInfo.environment
    }

    // MARK: APIs

    /// Shows a schema's endpoints, from a file or a server's address.
    func openAPI(_ source: String) {
        let existing = tabs.first { if case .api(let model) = $0 { model.source == source } else { false } }
        if let existing { return show(existing) }
        openBeside(.api(APIModel(source: source)), source: selectedID)
    }

    /// Asks for the address a server serves its schema from, as FastAPI does.
    func askForAPI() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Open API Schema")
        alert.addButton(withTitle: String(localized: "Open"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = UserDefaults.standard.string(forKey: "apiAddress") ?? "http://localhost:8000/openapi.json"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return }
        UserDefaults.standard.set(field.stringValue, forKey: "apiAddress")
        openAPI(field.stringValue.contains("://") ? field.stringValue : "http://" + field.stringValue)
    }

    func load(_ model: APIModel) async {
        await model.load(environment: await shellEnvironment?.value ?? [:])
    }

    /// The schema as an assistant working in the project would name it.
    func schemaName(of model: APIModel) -> String {
        model.isRemote ? model.source : relativePath(of: URL(filePath: model.source, directoryHint: .notDirectory))
    }

    /// Previews whatever is at the cursor or a clicked place.
    func previewSelection(at location: Int? = nil) {
        guard let document = selectedDocument, canPreview else { return NSSound.beep() }
        let source = selectedID
        // Reading a schema runs none of the project's code.
        if isSchema(document) {
            if document.isDirty { _ = save(document) }
            return openAPI(document.url.plainPath)
        }
        // Building runs the project's own code.
        whenTrusted { [self] in
            if document.url.pathExtension.lowercased() == "html" {
                return preview(PreviewTarget(kind: .page(document.url.plainPath)), beside: source)
            }
            switch previewTarget(in: document, at: location) {
            case .component(let component)?:
                preview(target(for: component, in: document.url), beside: source)
            case .usage(let usage)?:
                previewUsage(usage, in: document, beside: source)
            case .none:
                errorMessage = String(localized: "There’s no component here to preview.")
            }
        }
    }

    private func target(for component: ReactSource.Component, in file: URL, props: [String: String] = [:]) -> PreviewTarget {
        PreviewTarget(kind: .component(file: file, component),
                      isPage: props.isEmpty && ReactSource.isPage(component, at: relativePath(of: file)), props: props)
    }

    /// Shows an element the way it's written here: finds where its component
    /// is declared and gives it the same values.
    private func previewUsage(_ usage: ReactSource.Usage, in document: Document, beside source: Tab.ID?) {
        guard let editor = document.editor else { return }
        Task {
            let found = await intelligence?.definition(document, at: editor.position(usage.location)) ?? []
            var file = document.url, line: Int?
            if let place = found.first { (file, line) = (place.url, place.range.start.line) }
            guard let text = documents.first(where: { $0.url == file })?.editor?.text ?? (try? String(contentsOf: file, encoding: .utf8)) else { return NSSound.beep() }
            let all = ReactSource.components(in: text)
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            // The declaration on the line the definition points at.
            let offset = line.map { lines.prefix($0 + 1).reduce(0) { $0 + $1.utf16.count + 1 } - 1 }
            guard let component = offset.flatMap({ end in all.last { $0.location <= end }?.component })
                    ?? all.first(where: { $0.component.name == usage.name })?.component,
                  PreviewModel.canPreview(file), !relativePath(of: file).contains("node_modules/") else {
                errorMessage = String(localized: "\(usage.name) comes from a package, so it can’t be previewed on its own.")
                return
            }
            preview(target(for: component, in: file, props: usage.props), beside: source)
        }
    }

    private func preview(_ target: PreviewTarget, beside source: Tab.ID?) {
        if let existing = previews.first(where: { $0.shows(target) }) {
            existing.update(target)
            if let tab = tab(for: existing.id) { show(tab) }
            return
        }
        let model = PreviewModel(target)
        model.project = { [weak self] in
            guard let self, isTrusted, let shellEnvironment,
                  let folder = folder ?? model.file?.deletingLastPathComponent() else { return nil }
            return (folder, shellEnvironment)
        }
        openBeside(.preview(model), source: source)
        model.start()
    }

    /// Selects a tab in its pane and leaves the keyboard where it is.
    private func show(_ tab: Tab) {
        pane(containing: tab.id)?.selectedID = tab.id
    }

    /// Puts a new tab next to the one it's about: with the other previews if
    /// there are some, else in a neighboring pane, else in a new one.
    private func openBeside(_ tab: Tab, source: Tab.ID?) {
        let origin = source.flatMap { pane(containing: $0) } ?? activePane
        let withPreviews = orderedPanes.first { pane in
            pane !== origin && pane.tabs.contains { if case .preview = $0 { true } else { false } }
        }
        let neighbor = [PaneEdge.right, .left, .bottom, .top].lazy
            .compactMap { self.layout.neighbor(of: origin.id, toward: $0) }.first.flatMap { panes[$0] }
        // An empty pane has nothing to sit beside.
        let empty = origin.tabs.isEmpty ? origin : nil
        if let destination = empty ?? withPreviews ?? neighbor ?? addPane(beside: origin, at: .right) ?? addPane(beside: origin, at: .bottom) {
            destination.tabs.append(tab)
            destination.selectedID = tab.id
        } else {
            insertAfterSelected(tab)
            select(tab)
        }
    }

    // MARK: What's running

    @ObservationIgnored private let running = RunningModel()
    /// The memory in use, while the window should mention it.
    private(set) var memoryNotice: UInt64?
    @ObservationIgnored private var hasMentionedMemory = false

    func openRunning() {
        memoryNotice = nil
        if tab(for: running.id) == nil { insertAfterSelected(.running(running)) }
        activate(.running(running))
    }

    /// Mentions, once, that memory use can be seen and reduced.
    func watchMemory() async {
        while !Task.isCancelled, !hasMentionedMemory, !UserDefaults.standard.bool(forKey: "hidesMemoryNotice") {
            try? await Task.sleep(for: .seconds(30))
            await running.measure(self)
            guard running.sizes.total > 1_200_000_000, tab(for: running.id) == nil else { continue }
            memoryNotice = running.sizes.total
            hasMentionedMemory = true
        }
    }

    func dismissMemoryNotice(forever: Bool) {
        memoryNotice = nil
        if forever { UserDefaults.standard.set(true, forKey: "hidesMemoryNotice") }
    }

    func closeUnchangedFiles() {
        for tab in tabs where tab.document.map({ !$0.isDirty }) == true { close(tab) }
    }

    // MARK: Python

    private var environmentKey: String { "python:" + (folder?.plainPath ?? "") }

    /// The virtual environment chosen by hand, or nil for the nearest one.
    private(set) var pythonEnvironment: URL?

    var pythonEnvironments: [URL] { folder.map(PythonProject.environments) ?? [] }

    private var chosenInterpreter: URL? { pythonEnvironment?.appending(path: "bin/python", directoryHint: .notDirectory) }

    private func loadEnvironment(in folder: URL) -> Task<[String: String], Never> {
        let saved = UserDefaults.standard.string(forKey: environmentKey).map { URL(filePath: $0, directoryHint: .isDirectory) }
        pythonEnvironment = saved.flatMap { pythonEnvironments.contains($0) ? $0 : nil }
        let chosen = pythonEnvironment?.plainPath
        return Task {
            var environment = await ShellEnvironment.load(in: folder)
            environment["CODE_WINDOW_VENV"] = chosen
            return environment
        }
    }

    /// Uses another virtual environment for running, checking and completion.
    func choosePythonEnvironment(_ environment: URL?) {
        guard let folder else { return }
        UserDefaults.standard.set(environment?.plainPath, forKey: environmentKey)
        let task = loadEnvironment(in: folder)
        shellEnvironment = task
        guard intelligence != nil else { return }
        // The language servers only look when they start.
        intelligence?.stop()
        let new = CodeIntelligence(folder: folder, environment: task)
        intelligence = new
        for document in documents where document.state == .ready {
            document.problems = []
            new.didOpen(document)
        }
        if checker.hasChecked { checkProject() }
    }

        func setFormatsWebOnSave(_ isOn: Bool) {
        EditorSettings.shared.user.formatWebOnSave = isOn
        guard isOn, isTrusted, let folder, let shellEnvironment else { return }
        Task {
            let tools = LanguageTools(environment: await shellEnvironment.value)
            guard prettier(for: folder.appending(path: "package.json"), tools: tools) == nil else { return }
            let alert = NSAlert()
            alert.messageText = String(localized: "Install Prettier?")
            alert.informativeText = String(localized: "This project has none. A copy is downloaded into the app’s folder.")
            alert.addButton(withTitle: String(localized: "Install"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return EditorSettings.shared.user.formatWebOnSave = false }
            do { try await tools.install(packages: ["prettier@3"]) } catch { errorMessage = error.localizedDescription }
        }
    }

    /// The project's own Prettier, from the file's folder up, or else the app's.
    private func prettier(for file: URL, tools: LanguageTools) -> URL? {
        var directory = file.deletingLastPathComponent()
        while let folder, directory.plainPath == folder.plainPath || directory.isInside(folder) {
            let own = directory.appending(path: "node_modules/prettier/bin/prettier.cjs", directoryHint: .notDirectory)
            if FileManager.default.fileExists(atPath: own.plainPath) { return own }
            if directory.plainPath == folder.plainPath { break }
            directory = directory.deletingLastPathComponent()
        }
        return tools.package("prettier")?.appending(path: "bin/prettier.cjs", directoryHint: .notDirectory)
    }

    /// Formats a saved file and saves it again, unless it was edited in the
    /// meantime.
    private func tidy(_ document: Document) {
        guard let folder, isTrusted, let shellEnvironment, let editor = document.editor else { return }
        let revision = editor.revision, text = editor.text
        Task {
            let environment = await shellEnvironment.value
            let tools = LanguageTools(environment: environment)
            let result: String?
            if document.language == .python {
                guard let command = tools.command(for: .ruff, project: folder) else { return }
                result = await PythonProject.tidy(text, file: document.url, ruff: command.executable, environment: command.environment)
            } else {
                guard let prettier = prettier(for: document.url, tools: tools) else { return }
                result = await TextFilter.run(
                    text, through: URL(filePath: "/usr/bin/env"), ["node", prettier.plainPath, "--stdin-filepath", document.url.plainPath],
                    in: folder, environment: environment)
            }
            guard let tidied = result, editor.revision == revision, tidied != text else { return }
            let whole = PositionRange(start: editor.position(0), end: editor.position((editor.textView.string as NSString).length))
            editor.apply([Edit(range: whole, newText: tidied)])
            _ = try? document.save()
        }
    }

    /// Runs pytest on the whole project, the current file, or the test at the cursor.
    func runTests(file: Bool = false, atCursor: Bool = false) {
        // A web project's tests are Vitest's, also with no file of it in front.
        let language = selectedDocument?.language
        if [.javascript, .typescript, .tsx].contains(language) || (language != .python && !packageScripts.isEmpty) {
            return runVitest(file: file, atCursor: atCursor)
        }
        var target: URL?, test: String?
        if file || atCursor {
            guard let document = selectedDocument, document.language == .python, !document.isDirty || save(document) else { return NSSound.beep() }
            target = document.url
            if atCursor {
                guard let name = PythonProject.test(at: document.cursor.line - 1, in: document.editor?.text ?? "")
                else { return NSSound.beep() }
                test = name
            }
        } else if !saveAll() {
            return
        }
        guard let project = folder ?? target?.deletingLastPathComponent() else { return NSSound.beep() }
        start(.tests(target, test: test, project: project, interpreter: chosenInterpreter))
    }

    /// Runs Vitest on the package, the current file or its test, or the test at
    /// the cursor.
    private func runVitest(file: Bool, atCursor: Bool) {
        guard let folder, saveAll() else { return NSSound.beep() }
        let document = selectedDocument
        // The nearest package.
        var package = document?.url.deletingLastPathComponent() ?? folder
        while package.isInside(folder), !FileManager.default.fileExists(atPath: package.appending(path: "package.json").plainPath) {
            package = package.deletingLastPathComponent()
        }
        if !package.isInside(folder) { package = folder }
        guard file || atCursor else { return start(.vitest(nil, package: package)) }
        guard let document else { return NSSound.beep() }
        var target = document.url, test: String?
        let isTest = document.name.contains(/\.(test|spec)\./)
        if atCursor {
            guard isTest, let name = ProjectNavigation.testName(at: document.cursor.line - 1, in: document.editor?.text ?? "")
            else { return NSSound.beep() }
            test = name
        }
        guard !isTest else { return start(.vitest(target, test: test, package: package)) }
        // Asked on the code itself: run its test.
        Task {
            guard let found = await relatedFiles().first(where: { $0.role == .test }) else { return NSSound.beep() }
            target = folder.appending(path: found.path, directoryHint: .notDirectory)
            start(.vitest(target, package: package))
        }
    }

    private func startGit() {
        guard git == nil, let folder else { return }
        let environment = loadEnvironment(in: folder)
        loadPackageScripts()
        shellEnvironment = environment
        let intelligence = CodeIntelligence(folder: folder, environment: environment)
        self.intelligence = intelligence
        for document in documents where document.state == .ready { intelligence.didOpen(document) }

        let model = GitModel(folder: folder, environment: environment)
        model.runInTerminal = { [weak self] in self?.newTerminal(running: $0) }
        model.saveOpenFiles = { [weak self] in self?.saveAll() ?? true }
        git = model
        model.onHeadChange = { [weak self] in
            for document in self?.documents ?? [] { document.loadCommitted() }
        }
        model.start()
        loadReviewMark()
    }

    /// Opens the Git tab, or goes to it. There's one per window.
    func openGit() {
        guard folder != nil else { return }
        whenTrusted { [self] in
            guard let git else { return }
            if tab(for: git.id) == nil { insertAfterSelected(.git(git)) }
            select(.git(git))
        }
    }

    // MARK: Tabs and panes

    /// How the window is divided, and what each part holds.
    private(set) var layout: PaneTree<Pane.ID>
    private(set) var panes: [Pane.ID: Pane]
    /// The pane with the keyboard, where new tabs open.
    private(set) var activePaneID: Pane.ID
    /// A pane filling the whole window for now.
    private(set) var zoomedPaneID: Pane.ID?
    /// A tab or file being dragged, and where it would go.
    var drag: PaneDrag?
    /// Shows a folder, in this window if it has none, or else in another.
    @ObservationIgnored var openProject: ((URL) -> Void)?
    /// Where panes and tabs are on screen, for dropping onto them.
    @ObservationIgnored let anchors = PaneAnchors()
    /// The one tab that the next previewed file replaces.
    private(set) var previewID: Tab.ID?
    /// The tab that should get the keyboard as soon as it's on screen.
    @ObservationIgnored private var focusID: Tab.ID?
    /// The last tab of each kind, for switching between code and terminal.
    @ObservationIgnored private var lastFileID: Tab.ID?
    @ObservationIgnored private var lastTerminalID: Tab.ID?
    /// A tab that's waiting for an answer before it closes.
    var closing: Tab?

    var activePane: Pane { panes[activePaneID]! }
    var orderedPanes: [Pane] { layout.ids.compactMap { panes[$0] } }
    var paneCount: Int { panes.count }
    /// The tabs of every pane.
    var tabs: [Tab] { orderedPanes.flatMap(\.tabs) }
    var selectedID: Tab.ID? { activePane.selectedID }
    var selected: Tab? { activePane.selected }
    var selectedDocument: Document? { selected?.document }
    /// Each open file once, however many views it has.
    var documents: [Document] { tabs.compactMap { if case .file(let document) = $0 { document } else { nil } } }
    var hasUnsavedChanges: Bool { documents.contains(where: \.isDirty) }
    var hasRunningCommands: Bool { tabs.contains { $0.terminal?.runningCommand != nil } }

    func tab(for id: Tab.ID) -> Tab? {
        for pane in panes.values {
            if let tab = pane.tabs.first(where: { $0.id == id }) { return tab }
        }
        return nil
    }

    func pane(containing id: Tab.ID) -> Pane? {
        panes.values.first { pane in pane.tabs.contains { $0.id == id } }
    }

    /// Opens a file, or goes to its tab. A preview is replaced by the next
    /// one, unless it's edited or opened for real first.
    ///
    /// - Parameter showing: Text to select and scroll to.
    func open(_ url: URL, asPreview: Bool = false, mayBeNew: Bool = false, showing place: Document.Place? = nil) {
        if !isMovingInHistory, place != nil || !asPreview { history.willJump(from: currentPlace) }
        // The view in the pane being worked in, if it has one.
        if let existing = activePane.tabs.first(where: { $0.document?.url == url }) ?? tabs.first(where: { $0.document?.url == url }) {
            if case .mirror(let mirror) = existing { mirror.document.focus(mirror.editor) }
            else if let source = existing.document?.source { existing.document?.focus(source) }
            if let place { existing.document?.show(place) }
            if asPreview {
                select(existing)
            } else {
                if previewID == existing.id { previewID = nil }
                activate(existing)
            }
            return
        }
        let document = makeDocument(url, mayBeNew: mayBeNew)
        if let place { document.show(place) }
        let tab = Tab.file(document)
        if asPreview {
            let pane = activePane
            if let index = pane.tabs.firstIndex(where: { $0.id == previewID }), pane.tabs[index].document?.isDirty != true {
                if let old = pane.tabs[index].document {
                    old.editor?.closePanels()
                    intelligence?.didClose(old)
                }
                pane.tabs[index] = tab
            } else {
                insertAfterSelected(tab)
            }
            previewID = tab.id
            select(tab)
        } else {
            insertAfterSelected(tab)
            activate(tab)
        }
        Task { await document.load() }
    }

    private func makeDocument(_ url: URL, mayBeNew: Bool = false) -> Document {
        let document = Document(url: url, mayBeNew: mayBeNew)
        document.window = self
        // An edited preview becomes a normal tab.
        document.onEdit = { [weak self, weak document] in
            if let self, let document, previewID == document.id { previewID = nil }
        }
        return document
    }

    /// Opens a terminal in a folder, or in the workspace, and then may run a
    /// command in it.
    func newTerminal(in directory: URL? = nil, running command: String? = nil) {
        whenTrusted { [self] in
            // In a copy of a server's folder, a terminal is on the server.
            let command = command ?? remote?.project.terminalCommand
            let session = TerminalSession(directory: directory ?? folder ?? .homeDirectory)
            session.view.openReference = { [weak self, weak session] in self?.open($0, from: session?.directory) }
            session.onExit = { [weak self, weak session] in
                if let self, let session, let tab = tab(for: session.id) { close(tab) }
            }
            session.onEdit = { [weak self] in self?.open($0, mayBeNew: true) }
            let tab = Tab.terminal(session)
            insertAfterSelected(tab)
            activate(tab)
            if let command { session.run(command) }
        }
    }

    /// Goes to the last terminal, or from there back to the last file.
    func switchToTerminal() {
        if selected?.terminal != nil {
            if let tab = lastFileID.flatMap(tab(for:)) ?? tabs.last(where: { $0.document != nil }) { activate(tab) }
        } else if let tab = lastTerminalID.flatMap(tab(for:)) ?? tabs.last(where: { $0.terminal != nil }) {
            activate(tab)
        } else {
            newTerminal()
        }
    }

    private func insertAfterSelected(_ tab: Tab) {
        let pane = activePane
        let index = pane.tabs.firstIndex { $0.id == pane.selectedID }.map { $0 + 1 } ?? pane.tabs.endIndex
        pane.tabs.insert(tab, at: index)
    }

    /// Shows a tab in its pane and makes that pane the active one.
    func select(_ tab: Tab) {
        guard let pane = pane(containing: tab.id) else { return }
        pane.selectedID = tab.id
        activate(pane)
    }

    /// Tabs as they were last used, the latest first.
    @ObservationIgnored private var recentTabs: [Tab.ID] = []
    /// The order being walked while Control is held.
    @ObservationIgnored private var switching: (order: [Tab.ID], index: Int)?

    /// ⌃Tab: the tab used before this one, and further back while Control
    /// stays down.
    func switchTab(backwards: Bool = false) {
        var walk = switching ?? {
            let open = Set(tabs.map(\.id))
            var order = recentTabs.filter(open.contains)
            order += tabs.map(\.id).filter { !order.contains($0) }
            return (order, 0)
        }()
        guard walk.order.count > 1 else { return }
        walk.index = (walk.index + (backwards ? -1 : 1) + walk.order.count) % walk.order.count
        switching = walk
        if let tab = tab(for: walk.order[walk.index]) { activate(tab) }
    }

    /// Control came up: where the walk ended is now the latest.
    func endSwitchingTabs() {
        guard switching != nil else { return }
        switching = nil
        if let id = selectedID { remember(id) }
    }

    private func remember(_ id: Tab.ID) {
        guard switching == nil, recentTabs.first != id else { return }
        recentTabs.removeAll { $0 == id }
        recentTabs.insert(id, at: 0)
        if recentTabs.count > 100 { recentTabs.removeLast() }
    }

    /// Makes a pane the active one, such as after a click in it.
    func activate(_ pane: Pane) {
        if activePaneID != pane.id { activePaneID = pane.id }
        if zoomedPaneID != nil, zoomedPaneID != pane.id { zoomedPaneID = pane.id }
        guard let tab = pane.selected else {
            if !explorerSelection.isEmpty { explorerSelection = [] }
            return
        }
        remember(tab.id)
        switch tab {
        case .file(let document):
            lastFileID = tab.id
            if let source = document.source { document.focus(source) }
            intelligence?.didShow(document)
        case .mirror(let mirror):
            lastFileID = tab.id
            mirror.document.focus(mirror.editor)
        case .terminal(let session):
            lastTerminalID = tab.id
            if session.savesOnFocus { saveOnLeaving() }
        case .git, .preview, .running, .api, .chat: break
        }
        let url = tab.document?.url
        if let url { select(inExplorer: url) } else if !explorerSelection.isEmpty { explorerSelection = [] }
    }

    /// Selects a tab and puts the keyboard in it.
    func activate(_ tab: Tab) {
        if let url = tab.document?.url { remember(url) }
        select(tab)
        focusID = tab.takeKeyboard() ? nil : tab.id
    }

    /// Called when a tab's view has just been placed on screen.
    func tabDidAppear(_ id: Tab.ID) {
        if focusID == id, let tab = tab(for: id), tab.takeKeyboard() { focusID = nil }
    }

    func select(at index: Int) {
        let tabs = activePane.tabs
        if tabs.indices.contains(index) { activate(tabs[index]) }
    }

    func selectNeighbor(offset: Int) {
        let tabs = activePane.tabs
        guard let index = tabs.firstIndex(where: { $0.id == selectedID }) else { return }
        activate(tabs[(index + offset + tabs.count) % tabs.count])
    }

    /// Closes a tab, asking first if that would lose edits or stop a program.
    func requestClose(_ tab: Tab) {
        let needsAnswer = switch tab {
        case .file(let document): document.isDirty && !hasMirror(of: document)
        case .mirror: false
        case .terminal(let session): session.isBusy
        case .git, .preview, .running, .api, .chat: false
        }
        if needsAnswer {
            select(tab)
            closing = tab
        } else {
            close(tab)
        }
    }

    func close(_ tab: Tab) {
        guard let pane = pane(containing: tab.id), let index = pane.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tab.terminal?.terminate()
        if case .preview(let model) = tab { model.close() }
        if case .api(let model) = tab { model.close() }
        if case .chat(let model) = tab { model.session.stop() }
        tab.document?.closeRichMarkdown(tab.id)
        if case .mirror(let mirror) = tab {
            mirror.document.removeMirror(mirror.editor)
        } else if case .file(let document) = tab {
            document.editor?.closePanels()
            if let (other, place, mirror) = firstMirror(of: document) {
                // The file stays open: that view becomes its main tab.
                document.removeMirror(mirror.editor)
                other.tabs[place] = .file(document)
                if other.selectedID == mirror.id { other.selectedID = document.id }
            } else {
                intelligence?.didClose(document)
                closedFiles = Array((closedFiles + [document.url]).suffix(30))
            }
        }
        let wasActive = pane.id == activePaneID
        take(at: index, from: pane)
        if pane.tabs.isEmpty, panes.count > 1 {
            close(pane)
        } else if wasActive {
            if let next = pane.selected { activate(next) } else { explorerSelection = [] }
        }
    }

    // MARK: Several views of a file

    private func firstMirror(of document: Document) -> (Pane, Int, FileMirror)? {
        for pane in orderedPanes {
            for (index, tab) in pane.tabs.enumerated() {
                if case .mirror(let mirror) = tab, mirror.document === document { return (pane, index, mirror) }
            }
        }
        return nil
    }

    private func hasMirror(of document: Document) -> Bool { firstMirror(of: document) != nil }

    /// Shows the current file a second time, in a new pane beside this one.
    @discardableResult
    func openAnotherView(_ edge: PaneEdge = .right) -> Bool {
        guard let document = selectedDocument, document.state == .ready else { return false }
        let pane = activePane
        guard canSplit(pane, at: edge), let editor = document.addMirror(), let new = addPane(beside: pane, at: edge) else {
            NSSound.beep()
            return false
        }
        let tab = Tab.mirror(FileMirror(document: document, editor: editor))
        new.tabs = [tab]
        new.selectedID = tab.id
        activate(tab)
        editor.show(editor.textView.selectedRange())
        return true
    }

    /// Removes a tab from a pane, showing its neighbor if it was selected.
    private func take(at index: Int, from pane: Pane) {
        let tab = pane.tabs.remove(at: index)
        if pane.selectedID == tab.id {
            pane.selectedID = pane.tabs.isEmpty ? nil : pane.tabs[min(index, pane.tabs.count - 1)].id
        }
    }

    // MARK: Panes

    /// Removes an empty pane and gives its room to the others.
    func close(_ pane: Pane) {
        guard pane.tabs.isEmpty, panes.count > 1, let index = layout.ids.firstIndex(of: pane.id),
              let rest = layout.removing(pane.id)
        else { return }
        layout = rest
        panes[pane.id] = nil
        if zoomedPaneID == pane.id { zoomedPaneID = nil }
        guard activePaneID == pane.id, let next = panes[rest.ids[max(0, index - 1)]] else { return }
        activePaneID = next.id
        if let tab = next.selected { activate(tab) } else { activate(next) }
    }

    func canSplit(_ pane: Pane, at edge: PaneEdge) -> Bool {
        layout.splitting(pane.id, at: edge, adding: UUID()) != nil
    }

    /// Adds an empty pane beside another. Returns nil if there's no more room.
    private func addPane(beside pane: Pane, at edge: PaneEdge) -> Pane? {
        let new = Pane()
        guard let result = layout.splitting(pane.id, at: edge, adding: new.id) else { return nil }
        panes[new.id] = new
        layout = result
        zoomedPaneID = nil
        return new
    }

    /// Splits the active pane. The selected tab moves over, unless it's the
    /// only one, which leaves the new pane empty for what's opened next.
    func split(_ edge: PaneEdge) {
        // A file is shown twice, so both halves have it.
        if selectedDocument?.state == .ready {
            openAnotherView(edge)
            return
        }
        let pane = activePane
        if pane.tabs.count > 1, let id = pane.selectedID {
            move(id, to: .edge(edge), of: pane)
        } else if let new = addPane(beside: pane, at: edge) {
            activePaneID = new.id
            explorerSelection = []
            NSApp.keyWindow?.makeFirstResponder(nil)
        } else {
            NSSound.beep()
        }
    }

    /// Moves a tab to a pane, or into a new one beside it.
    func move(_ id: Tab.ID, to place: PaneDrag.Place, of target: Pane) {
        guard let source = pane(containing: id), let from = source.tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = source.tabs[from]
        var destination = target
        var index: Int
        switch place {
        case .edge(let edge):
            // Alone in its pane, a tab has nowhere to split off to.
            if source === target, source.tabs.count == 1 { return }
            guard let new = addPane(beside: target, at: edge) else { return NSSound.beep() }
            destination = new
            index = 0
        case .center:
            if source === target { return }
            index = target.tabs.count
        case .tab(let position):
            index = position
            if source === target, from < position { index -= 1 }
        }
        take(at: from, from: source)
        destination.tabs.insert(tab, at: min(max(0, index), destination.tabs.count))
        destination.selectedID = id
        if previewID == id { previewID = nil }
        activate(tab)
        if source !== destination, source.tabs.isEmpty { close(source) }
    }

    /// Puts a file dragged from the explorer in a pane.
    func open(_ url: URL, at place: PaneDrag.Place, of target: Pane) {
        if let existing = tabs.first(where: { $0.document?.url == url }) {
            // The preview that the press just opened has to stay put.
            if previewID == existing.id { previewID = nil }
            // Alone in the target, it's already where it was dragged.
            return move(existing.id, to: place, of: target)
        }
        var destination = target
        var index = target.tabs.count
        if case .edge(let edge) = place {
            guard let new = addPane(beside: target, at: edge) else { return NSSound.beep() }
            destination = new
            index = 0
        } else if case .tab(let position) = place {
            index = position
        }
        let document = makeDocument(url)
        let tab = Tab.file(document)
        destination.tabs.insert(tab, at: min(max(0, index), destination.tabs.count))
        destination.selectedID = tab.id
        activate(tab)
        Task { await document.load() }
    }

    func focusPane(_ edge: PaneEdge) {
        guard let id = layout.neighbor(of: activePaneID, toward: edge), let pane = panes[id] else { return NSSound.beep() }
        activePaneID = id
        if let tab = pane.selected {
            activate(tab)
        } else {
            activate(pane)
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
    }

    func toggleZoom() {
        zoomedPaneID = zoomedPaneID == nil && panes.count > 1 ? activePaneID : nil
        selected.map(activate)
    }

    func moveDivider(at path: [Int], index: Int, to share: Double) {
        layout = layout.moving(dividerAt: path, index: index, to: share)
    }

    func evenPanes(at path: [Int]) {
        layout = layout.evening(at: path)
    }

    // MARK: Jumping

    private(set) var history = JumpHistory()
    @ObservationIgnored private var isMovingInHistory = false

    private var currentPlace: JumpHistory.Place? {
        guard let document = selectedDocument, let editor = document.editor else { return nil }
        return .init(url: document.url, location: editor.textView.selectedRange().location)
    }

    func goBack() { move { $0.goBack(from: $1) } }
    func goForward() { move { $0.goForward(from: $1) } }

    private func move(_ step: (inout JumpHistory, JumpHistory.Place?) -> JumpHistory.Place?) {
        guard let place = step(&history, currentPlace) else { return }
        isMovingInHistory = true
        open(place.url, asPreview: true, showing: .range(NSRange(location: place.location, length: 0)))
        isMovingInHistory = false
        selected.map(activate)
    }

    func go(to location: Location) {
        // Reading a definition shouldn't fill the window with tabs.
        open(location.url, asPreview: true, showing: .lines(location.range))
        selected.map(activate)
    }

    /// The selected file with its cursor, if a language server knows it.
    private var question: (document: Document, editor: CodeEditor, position: Position)? {
        guard let document = selectedDocument, let editor = document.editor, document.intelligence?.canAnswer(document) == true else { return nil }
        return (document, editor, editor.position(editor.textView.selectedRange().location))
    }

    var canAskAboutCode: Bool { selectedDocument.map { intelligence?.canAnswer($0) == true } ?? false }

    /// Goes to where a name is defined. If the cursor is already there, or
    /// there are several places, it lists them all.
    func goToDefinition() {
        // A string such as "/shop/cart" leads to its page, not to a symbol.
        if let address = addressAtCursor {
            return _ = Task { if await !openRoute(address) { goToSymbol() } }
        }
        goToSymbol()
    }

    private func goToSymbol() {
        guard let (document, editor, position) = question else { return NSSound.beep() }
        Task {
            let found = await intelligence?.definition(document, at: position) ?? []
            let others = found.filter { !($0.url == document.url && $0.range.contains(position)) }
            // Several in one file belong together, such as overloads, or a type and a value.
            if let first = others.first, others.allSatisfy({ $0.url == first.url }) { go(to: first) }
            else if found.isEmpty { NSSound.beep() }
            else if others.isEmpty { findReferences() }
            else { await list(others, title: String(localized: "Definitions of \(editor.name(at: position))")) }
        }
    }

    func findReferences() {
        guard let (document, editor, position) = question else { return NSSound.beep() }
        let name = editor.name(at: position)
        Task {
            let found = await intelligence?.references(document, at: position) ?? []
            if found.isEmpty { return NSSound.beep() }
            await list(found, title: String(localized: "References to \(name)"))
        }
    }

    /// Shows places in the sidebar, like search results.
    private func list(_ locations: [Location], title: String) async {
        guard let folder else { return }
        var places: [String: [TextSearch.Place]] = [:]
        for location in locations {
            let path = location.url.plainPath
            let key = location.url.isInside(folder) ? String(path.dropFirst(folder.plainPath.count + 1)) : path
            places[key, default: []].append(.init(
                line: location.range.start.line, column: location.range.start.character,
                endLine: location.range.end.line, endColumn: location.range.end.character))
        }
        let results = await TextSearch.results(for: places, in: folder, openTexts: unsavedTexts)
        search.show(.init(title: title, results: results))
        show(.search)
    }

    // MARK: Problems

    /// The errors and warnings in all open files.
    var problemCounts: (errors: Int, warnings: Int) {
        let elsewhere = problemsElsewhere
        let errors = elsewhere.count { $0.severity == .error }
        return documents.reduce(into: (errors, elsewhere.count - errors)) { counts, document in
            for problem in document.problems {
                if problem.severity == .error { counts.0 += 1 }
                if problem.severity == .warning { counts.1 += 1 }
            }
        }
    }

    /// Goes to the next or previous error or warning, in this file first and
    /// then in the other open ones.
    func goToProblem(forward: Bool) {
        let documents = documents
        let current = documents.firstIndex { $0.id == selectedDocument?.id }
        let cursor = selectedDocument?.editor?.textView.selectedRange().location ?? 0
        func places(_ document: Document) -> [NSRange] {
            let ranges = document.problems.filter { $0.severity != .hint }.map(\.range).sorted { $0.location < $1.location }
            return forward ? ranges : ranges.reversed()
        }
        if let current, let next = places(documents[current]).first(where: { forward ? $0.location > cursor : $0.location < cursor }) {
            return show(next, in: documents[current])
        }
        // Round through the other files and back to the start of this one.
        let count = documents.count
        for step in 0..<count {
            let index = ((current ?? 0) + (forward ? step + 1 : count - step - 1)) % count
            if let first = places(documents[index]).first { return show(first, in: documents[index]) }
        }
        NSSound.beep()
    }

    private func show(_ range: NSRange, in document: Document) {
        history.willJump(from: currentPlace)
        activate(.file(document))
        document.show(.range(range))
    }

    // MARK: Changing code

    /// The name being changed, while asking for the new one.
    struct RenameRequest: Identifiable {
        let id = UUID()
        let document: Document
        let position: Position
        let name: String
    }
    var renameRequest: RenameRequest?

    func askToRename() {
        guard let (document, editor, position) = question else { return NSSound.beep() }
        let name = editor.name(at: position)
        if name.isEmpty { return NSSound.beep() }
        renameRequest = RenameRequest(document: document, position: position, name: name)
    }

    func rename(_ request: RenameRequest, to name: String) {
        guard !name.isEmpty, name != request.name else { return }
        Task {
            do {
                if let edit = try await intelligence?.rename(request.document, at: request.position, to: name) { try apply(edit) }
            } catch ServerError.refused(_, let message) {
                errorMessage = message
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Makes changes in several files. Open ones change in their tabs, so they
    /// can be undone there; others change on disk.
    func apply(_ edit: WorkspaceEdit) throws {
        guard let folder else { return }
        // Never touch packages or files of other projects.
        if let outside = edit.edits.keys.first(where: { !$0.isInside(folder) || $0.pathComponents.contains("node_modules") }) {
            errorMessage = String(localized: "Can’t change \(outside.lastPathComponent)")
            return
        }
        for (url, edits) in edit.edits {
            if let document = documents.first(where: { $0.url == url }), let editor = document.editor {
                let wasClean = !document.isDirty
                editor.apply(edits)
                // Files that had no unsaved changes shouldn't have any now.
                if wasClean, edit.edits.count > 1 { save(document) }
            } else {
                let text = try String(contentsOf: url, encoding: .utf8)
                try Data(Edit.apply(edits, to: text).utf8).write(to: url)
            }
        }
    }

    /// A menu with ways to fix the problems at the cursor.
    func showFixes() {
        guard let (document, editor, _) = question else { return NSSound.beep() }
        let selection = editor.textView.selectedRange(), line = (editor.textView.string as NSString).lineRange(for: selection)
        func touches(_ range: NSRange) -> Bool { range.location <= NSMaxRange(selection) && NSMaxRange(range) >= selection.location }
        // Exactly at the cursor, or else anywhere on the line.
        var found = document.problems.filter { touches($0.range) }
        if found.isEmpty { found = document.problems.filter { NSLocationInRange($0.range.location, line) } }
        let problems = found
        Task { [weak self] in
            let fixes = await self?.intelligence?.fixes(document, for: problems) ?? []
            let menu = NSMenu()
            for fix in fixes {
                menu.addItem(MenuAction.item(fix.title) {
                    Task {
                        guard let edit = await fix.edit() else { return NSSound.beep() }
                        do { try self?.apply(edit) } catch { self?.errorMessage = error.localizedDescription }
                    }
                })
            }
            for problem in problems {
                for fix in problem.fixes {
                    menu.addItem(MenuAction.item(fix.title) { self?.apply([fix], of: problem.revision, in: document) })
                }
            }
            if menu.items.isEmpty { menu.addItem(withTitle: String(localized: "No Fixes"), action: nil, keyEquivalent: "") }
            guard let place = editor.textView.rect(of: problems.first?.range.location ?? selection.location) else { return }
            menu.popUp(positioning: nil, at: NSPoint(x: place.minX, y: place.maxY + 4), in: editor.textView)
        }
    }

    /// Makes a linter's changes, unless the text has moved on since it looked.
    func apply(_ fixes: [LintMessage.Fix], of revision: Int, in document: Document) {
        guard let editor = document.source, editor.revision == revision else { return NSSound.beep() }
        var end = 0
        let edits = fixes.sorted { $0.range.location < $1.range.location }.compactMap { fix -> Edit? in
            // Changes that overlap wait for the next look.
            guard fix.range.location >= end else { return nil }
            end = NSMaxRange(fix.range)
            return Edit(range: PositionRange(start: editor.position(fix.range.location), end: editor.position(NSMaxRange(fix.range))), newText: fix.text)
        }
        editor.apply(edits)
    }

    func applyAllSuggestions() {
        guard let document = selectedDocument else { return }
        let suggestions = document.problems.filter { $0.severity == .suggestion }
        guard let revision = suggestions.first?.revision else { return NSSound.beep() }
        let safe = suggestions.compactMap { $0.fixes.first(where: \.isSafe) }
        guard !safe.isEmpty else { return NSSound.beep() }
        apply(safe, of: revision, in: document)
    }

    // MARK: Tailwind

    struct Tailwind {
        var classes: [String]
        var colors: [String: ColorLiteral.RGBA]
        var names: Set<String>
    }

    /// Each package's classes, by its folder.
    @ObservationIgnored private var tailwinds: [String: Tailwind] = [:]

    private func packageFolder(of file: URL) -> String? {
        guard let folder else { return nil }
        var directory = file.deletingLastPathComponent()
        while directory.plainPath == folder.plainPath || directory.isInside(folder) {
            if FileManager.default.fileExists(atPath: directory.appending(path: "package.json").plainPath) { return directory.plainPath }
            directory = directory.deletingLastPathComponent()
        }
        return nil
    }

    func tailwind(for document: Document) -> Tailwind? {
        tailwinds.isEmpty ? nil : packageFolder(of: document.url).flatMap { tailwinds[$0] }
    }

    /// Asks the project's Tailwind what it has, once for each package.
    func loadTailwind(for document: Document) async {
        guard isTrusted, let folder, let shellEnvironment, [.html, .tsx, .javascript, .typescript].contains(document.language),
              let package = packageFolder(of: document.url), tailwinds[package] == nil,
              (try? String(contentsOfFile: package + "/package.json", encoding: .utf8))?.contains("tailwindcss") == true else { return }
        tailwinds[package] = Tailwind(classes: [], colors: [:], names: [])
        guard let found = try? await ComponentPreview.tailwind(
            project: folder.plainPath, file: document.url.plainPath, environment: await shellEnvironment.value) else { return }
        let colors = found.colors.compactMapValues { ColorLiteral.find(in: $0).first?.color }
        tailwinds[package] = Tailwind(classes: found.classes, colors: colors, names: Set(colors.keys))
        for editor in documents.flatMap(\.editors) { editor.textView.needsDisplay = true }
    }

    /// A change to a stylesheet may add colors and classes.
    func forgetTailwind() { tailwinds = [:] }

    func findUnrunTests() {
        guard let folder else { return }
        start(.unrunTests(package: folder))
    }

    // MARK: Linting

    /// Has ESLint look at a file as it is now, if the project set it up.
    func lint(_ document: Document) async {
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled, isTrusted, let folder, let shellEnvironment, let editor = document.source else { return }
        let revision = editor.revision, text = editor.text
        let environment = await shellEnvironment.value
        let output: [LintMessage]?, source: String
        if document.language == .shell {
            // ShellCheck knows Bash and sh, but not zsh.
            guard !document.name.hasSuffix(".zsh"), !editor.firstLine.contains("zsh"),
                  let shellCheck = LanguageTools(environment: environment).shellCheck else { return }
            source = "ShellCheck"
            output = await TextFilter.run(
                text, through: shellCheck, ["-f", "json1", "-"], in: document.url.deletingLastPathComponent(),
                environment: environment, allowsFailure: true).flatMap(LintMessage.parseShellCheck)
        } else {
            guard [.javascript, .typescript, .tsx].contains(document.language), let found = eslint(for: document.url, in: folder) else { return }
            source = "ESLint"
            output = await TextFilter.run(
                text, through: URL(filePath: "/usr/bin/env"),
                ["node", found.linter.plainPath, "--stdin", "--stdin-filename", document.url.plainPath, "-f", "json", "--no-warn-ignored"],
                in: found.directory, environment: environment, allowsFailure: true).flatMap(LintMessage.parse)
        }
        guard !Task.isCancelled, editor.revision == revision, let messages = output else { return }
        let lint = messages.map { message in
            let range = PositionRange(start: Position(line: message.line - 1, character: message.column - 1),
                                      end: Position(line: message.endLine - 1, character: message.endColumn - 1))
            var place = editor.range(range)
            // A rule about a whole function underlines only its first line.
            let first = (editor.textView.string as NSString).lineRange(for: NSRange(location: place.location, length: 0))
            place.length = max(1, min(place.length, max(0, NSMaxRange(first) - 1 - place.location)))
            return Problem(
                range: place, severity: !message.fixes.isEmpty ? .suggestion : message.isError ? .error : .warning,
                message: message.message, source: source, isUnused: false, kind: nil,
                fixes: message.fixes, revision: revision,
                diagnostic: Diagnostic(message: message.message, code: message.rule, range: range))
        }
        document.isLinted = true
        document.problems = (document.problems.filter { $0.kind != nil } + lint)
            .sorted { ($0.range.location, $0.severity.rawValue) < ($1.range.location, $1.severity.rawValue) }
        for editor in document.editors { editor.problemsDidChange() }
    }

    /// The nearest installed ESLint, where there's a setup file for it.
    private func eslint(for file: URL, in folder: URL) -> (linter: URL, directory: URL)? {
        var directory = file.deletingLastPathComponent(), setUp: URL?
        while directory.plainPath == folder.plainPath || directory.isInside(folder) {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.plainPath)) ?? []
            if setUp == nil, names.contains(where: { $0.hasPrefix("eslint.config.") || $0.hasPrefix(".eslintrc") }) { setUp = directory }
            let linter = directory.appending(path: "node_modules/eslint/bin/eslint.js", directoryHint: .notDirectory)
            if FileManager.default.fileExists(atPath: linter.plainPath) { return setUp.map { (linter, $0) } }
            if directory.plainPath == folder.plainPath { break }
            directory = directory.deletingLastPathComponent()
        }
        return nil
    }

    func formatFile() {
        guard let document = selectedDocument, let editor = document.editor else { return }
        if document.language == .shell { return formatShell(document, editor) }
        Task {
            let revision = editor.revision
            let edits = await intelligence?.format(document, rules: editor.textView.rules) ?? []
            if editor.revision == revision { editor.apply(edits) }
        }
    }

    private func formatShell(_ document: Document, _ editor: CodeEditor) {
        guard let folder, isTrusted, let shellEnvironment else { return NSSound.beep() }
        let revision = editor.revision, text = editor.text, unit = editor.textView.rules.indentUnit
        Task {
            let environment = await shellEnvironment.value
            guard let shfmt = LanguageTools(environment: environment).shfmt else {
                return errorMessage = String(localized: "Formatting shell scripts needs shfmt: brew install shfmt")
            }
            let result = await TextFilter.run(
                text, through: shfmt, ["-i", unit == "\t" ? "0" : "\(unit.count)", "--filename", document.url.plainPath],
                in: folder, environment: environment)
            guard let formatted = result else { return NSSound.beep() }
            guard editor.revision == revision, formatted != text else { return }
            let whole = PositionRange(start: editor.position(0), end: editor.position(editor.textView.characters.length))
            editor.apply([Edit(range: whole, newText: formatted)])
        }
    }

    /// A script you just wrote can't be run as `./name` until it's executable.
    private func offerExecutable(_ document: Document) {
        guard document.wasEmpty, document.editor?.firstLine.hasPrefix("#!") == true,
              !FileManager.default.isExecutableFile(atPath: document.url.plainPath) else { return }
        document.wasEmpty = false
        let url = document.url
        // After the save that led here has finished.
        Task {
            let alert = NSAlert()
            alert.messageText = String(localized: "Make “\(url.lastPathComponent)” executable?")
            alert.addButton(withTitle: String(localized: "Make Executable"))
            alert.addButton(withTitle: String(localized: "Not Now"))
            if alert.runModal() == .alertFirstButtonReturn { makeExecutable(url) }
        }
    }

    // MARK: Running

    /// Whether the selected file can be run.
    var canRun: Bool {
        [.shell, .python, .javascript, .typescript, .modelfile].contains(selectedDocument?.language) && selectedDocument?.state == .ready
    }

    /// Saves the selected file and runs it in the Run panel.
    func runSelected() {
        if let remote, selectedDocument?.language != .modelfile { return runOnServer(remote) }
        guard selectedDocument?.language != .modelfile else { return createModel(thenRun: true) }
        guard canRun, let document = selectedDocument, !document.isDirty || save(document) else { return }
        let project = folder ?? document.url.deletingLastPathComponent()
        guard let script = Script.file(
            document.url, firstLine: document.editor?.firstLine ?? "",
            isExecutable: FileManager.default.isExecutableFile(atPath: document.url.plainPath), project: project,
            interpreter: chosenInterpreter)
        else { return NSSound.beep() }
        start(script)
    }

    /// Runs the selected lines, or the line with the cursor.
    func runSelection() {
        guard selectedDocument?.language != .modelfile else { return createModel(thenRun: false) }
        guard canRun, let document = selectedDocument, let textView = document.editor?.textView else { return }
        let text = textView.string as NSString
        var range = textView.selectedRange()
        if range.length == 0 { range = text.lineRange(for: range) }
        let code = Self.unindented(text.substring(with: range))
        guard !code.isEmpty else { return NSSound.beep() }
        let project = folder ?? document.url.deletingLastPathComponent()
        let language: Script.Language = switch document.language {
        case .python: .python
        case .shell: .bash
        default: .node
        }
        start(.code(code, language, in: project, project: project))
    }

    /// Without the indent the lines share, so Python takes a part of a block.
    private static func unindented(_ code: String) -> String {
        let lines = code.split(separator: "\n", omittingEmptySubsequences: false)
        let indent = lines.filter { !$0.allSatisfy(\.isWhitespace) }
            .map { $0.prefix { $0 == " " || $0 == "\t" }.count }.min() ?? 0
        return lines.map { String($0.dropFirst(indent)) }.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    func showRunPanel() {
        run.show(focusing: true)
    }

    func closeRunPanel() {
        run.isVisible = false
        if let tab = selected { activate(tab) }
    }

    /// What's in the Run panel's field: an answer for the running program, or
    /// else code to run.
    func runTypedCode() {
        if run.isRunning {
            run.send(run.input)
            run.input = ""
            return
        }
        let code = run.input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return }
        run.remember(code)
        run.input = ""
        let project = folder ?? .homeDirectory
        start(.code(code, run.language, in: project, project: project, interpreter: chosenInterpreter))
    }

    /// Runs with the same environment as a terminal would have.
    private func start(_ script: Script) {
        if let remote {
            return errorMessage = String(localized: "This folder is a copy from \(remote.project.host), so running it here would run it on your Mac. Use a terminal (⌃`), which opens on the server.")
        }
        whenTrusted { [self] in
            run.isVisible = true
            let folder = folder ?? .homeDirectory
            let environment = shellEnvironment ?? Task { await ShellEnvironment.load(in: folder) }
            shellEnvironment = environment
            Task { run.run(script, environment: await environment.value) }
        }
    }

    /// For scripts that need a real terminal: saves the file and runs it in
    /// one, reusing one that has nothing to do.
    /// Sends the file, then runs it in a terminal on the server.
    private func runOnServer(_ remote: RemoteModel) {
        guard let document = selectedDocument, !document.isDirty || save(document), let folder, document.url.isInside(folder) else { return }
        let path = String(document.url.plainPath.dropFirst(folder.plainPath.count + 1))
        let program = document.language == .python ? "python3" : document.language == .shell ? "bash" : "node"
        remote.changedHere([path])
        Task {
            await remote.finished()
            guard remote.failure == nil, !remote.conflicts.contains(path) else { return NSSound.beep() }
            let command = "cd \(remote.project.quotedPath) && \(program) \(ShellCommand.quote("./" + path))"
            newTerminal(running: "ssh -t \(ShellCommand.quote(remote.project.host)) \(ShellCommand.quote(command))")
        }
    }

    func runSelectedInTerminal() {
        if let remote, selectedDocument?.language != .modelfile { return runOnServer(remote) }
        guard selectedDocument?.language != .modelfile else { return createModel(thenRun: true) }
        guard canRun, let document = selectedDocument, !document.isDirty || save(document) else { return }
        runInTerminal(from: document.url.deletingLastPathComponent()) { [self] directory in
            switch document.language {
            case .python: ShellCommand.python(script: document.url, from: directory, project: folder ?? directory, interpreter: chosenInterpreter)
            case .javascript, .typescript: "node " + ShellCommand.quote(document.url.plainPath)
            default:
                ShellCommand.run(
                    script: document.url, from: directory, firstLine: document.editor?.firstLine ?? "",
                    isExecutable: FileManager.default.isExecutableFile(atPath: document.url.plainPath))
            }
        }
    }

    /// `ollama create` for the Modelfile in front, and then a chat with it.
    func createModel(thenRun: Bool) {
        guard let document = selectedDocument, document.language == .modelfile, document.state == .ready,
              !document.isDirty || save(document) else { return NSSound.beep() }
        let name = ShellCommand.quote(Modelfile.modelName(fileName: document.name, text: document.editor?.text ?? ""))
        var command = "ollama create \(name) -f \(ShellCommand.quote(document.url.plainPath))"
        if thenRun { command += " && ollama run \(name)" }
        runInTerminal(from: document.url.deletingLastPathComponent()) { _ in command }
    }

    /// Types a command into a terminal that has nothing to do, or a new one.
    private func runInTerminal(from fallback: URL, command: @escaping (URL) -> String) {
        whenTrusted { [self] in
            let last = lastTerminalID.flatMap(tab(for:))
            let idle = ([last].compactMap { $0 } + tabs).first { $0.terminal?.acceptsCommand == true }
            let directory = idle?.terminal?.directory ?? folder ?? fallback
            let command = command(directory)
            if let idle {
                activate(idle)
                idle.terminal?.run(command)
            } else {
                newTerminal(in: directory, running: command)
            }
        }
    }

    func makeExecutable(_ url: URL) {
        perform { try FileOperations.makeExecutable(url) }
    }

    // MARK: Saving

    /// Saves a file. Returns false if it's still unsaved, because of an error
    /// or because the file changed on disk.
    /// Trailing spaces go and a final line break comes, as one step to undo.
    /// In Markdown two spaces at the end mean something.
    private func trim(_ document: Document) {
        let preferences = preferences(for: document.url)
        guard let editor = document.editor, editor.textView.isEditable else { return }
        // In Markdown two spaces at the end mean something.
        let changes = TextCleanup.changes(
            for: editor.text, trim: preferences.trimOnSave == true && document.language != .markdown,
            finalNewline: preferences.finalNewline == true && document.language != .markdown, lineEnding: preferences.endOfLine)
        guard !changes.isEmpty else { return }
        editor.apply(changes.map {
            Edit(range: PositionRange(start: editor.position($0.range.location), end: editor.position(NSMaxRange($0.range))), newText: $0.replacement)
        })
    }

    @discardableResult
    func save(_ document: Document, overwriting: Bool = false) -> Bool {
        trim(document)
        if document.language == .css { forgetTailwind() }
        do {
            let isSaved = try document.save(overwriting: overwriting)
            if isSaved { offerExecutable(document) }
            if !isSaved { select(.file(document)) }
            else if document.language == .python ? preferences(for: document.url).formatPythonOnSave == true
                : preferences(for: document.url).formatWebOnSave == true && [.javascript, .typescript, .tsx, .html, .css, .json, .markdown].contains(document.language) {
                tidy(document)
            }
            return isSaved
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Stops at the first file that can't be saved.
    @discardableResult
    func saveAll() -> Bool {
        documents.filter(\.isDirty).allSatisfy { save($0) }
    }

    // MARK: Explorer

    var explorerSelection: Set<URL> = []

    /// Selects one row, unless it's already among the selected ones.
    private func select(inExplorer url: URL) {
        if !explorerSelection.contains(url) { explorerSelection = [url] }
    }
    /// The file whose name is being edited.
    var renaming: URL?

    func explorerDidSelect(_ url: URL) {
        guard selectedDocument?.url.plainPath != url.plainPath, isFile(url) else { return }
        open(url, asPreview: true)
    }

    func isFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.plainPath, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    /// Where a new file goes: the selected folder, or the selected file's.
    var folderForNewItems: URL? {
        guard let url = explorerSelection.min(by: { $0.plainPath < $1.plainPath }), let folder, url.isInside(folder) else { return folder }
        return isFile(url) ? url.deletingLastPathComponent() : url
    }

    func createItem(in folder: URL, isDirectory: Bool) {
        perform {
            let url = try isDirectory ? FileOperations.createFolder(in: folder) : FileOperations.createFile(in: folder)
            show(.files)
            Task {
                // The row has to exist before its name can be edited.
                await reveal(folder)
                renaming = url
            }
        }
    }

    /// Opens the folders down to this one and reads it again.
    private func reveal(_ target: URL) async {
        var node = root
        while let current = node {
            await current.load()
            current.isExpanded = true
            if current.item.url == target { return }
            node = current.children?.first { $0.item.isDirectory && target.isInside($0.item.url) }
        }
    }

    func finishRenaming(_ url: URL, to name: String?) {
        guard renaming == url else { return }
        renaming = nil
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name != url.lastPathComponent
        else { return }
        let parent = url.deletingLastPathComponent()
        let target = parent.appending(path: name, directoryHint: .notDirectory)
        Task {
            await relocate(url, to: target) { try FileOperations.rename(url, to: name) }
            await reveal(parent)
        }
    }

    /// The folder a drag is over in the explorer.
    var dropFolder: URL?

    /// Moves files and folders that were dragged into a folder of the project,
    /// or copies ones that come from outside it.
    func drop(_ urls: [URL], into target: URL, movingOutsiders: Bool) {
        guard let folder else { return }
        let inside = urls.filter { $0.isInside(folder) && FileOperations.canMove($0, into: target) }
        let outside = urls.filter { !$0.isInside(folder) }
        guard !inside.isEmpty || !outside.isEmpty else { return }
        let moving = FileOperations.outermost(inside)
        guard moving.isEmpty || confirmMove(moving, into: target) else { return }
        Task {
            var moved: [URL] = []
            for url in moving {
                let destination = target.appending(path: url.lastPathComponent, directoryHint: .notDirectory)
                await relocate(url, to: destination) { try FileOperations.move(url, into: target) }
                if FileManager.default.fileExists(atPath: destination.plainPath) { moved.append(destination) }
            }
            for url in outside {
                perform {
                    _ = try movingOutsiders ? FileOperations.move(url, into: target) : FileOperations.copy(url, into: target)
                }
            }
            for parent in Set(moving.map { $0.deletingLastPathComponent() }) { await reveal(parent) }
            await reveal(target)
            if moved.count > 1 { explorerSelection = Set(moved) }
        }
    }

    /// A drag is easy to make by accident, so moving asks first.
    private func confirmMove(_ urls: [URL], into target: URL) -> Bool {
        let key = "movesWithoutAsking"
        if UserDefaults.standard.bool(forKey: key) { return true }
        let alert = NSAlert()
        let name = urls.count == 1 ? urls[0].lastPathComponent : String(localized: "\(urls.count) items")
        alert.messageText = String(localized: "Move “\(name)” into “\(target.lastPathComponent)”?")
        alert.informativeText = String(localized: "JavaScript and TypeScript imports that point to it are updated too.")
        alert.addButton(withTitle: String(localized: "Move"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.showsSuppressionButton = true
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        if alert.suppressionButton?.state == .on { UserDefaults.standard.set(true, forKey: key) }
        return true
    }

    /// Renames or moves something, keeping open tabs and imports pointing at it.
    private func relocate(_ old: URL, to new: URL, by action: () throws -> URL) async {
        // The server has to be asked while everything is still in its place.
        var updates: WorkspaceEdit?
        if let intelligence, !FileManager.default.fileExists(atPath: new.plainPath), let sample = await Self.codeFile(in: old) {
            updates = await intelligence.importUpdates(moving: old, to: new, sample: sample)
        }
        func moved(_ url: URL) -> URL {
            guard url.isInside(old) else { return url }
            return URL(filePath: new.plainPath + url.plainPath.dropFirst(old.plainPath.count), directoryHint: .notDirectory)
        }
        perform {
            let result = try action()
            guard result != old else { return }
            for document in documents where document.url.isInside(old) { document.fileDidMove(to: moved(document.url)) }
            explorerSelection = [result]
            guard let updates, !updates.edits.isEmpty else { return }
            // The server named the files by where they were.
            let edits = Dictionary(updates.edits.map { (moved($0.key), $0.value) }, uniquingKeysWith: +)
            let clean = documents.filter { edits[$0.url] != nil && !$0.isDirty }
            try apply(WorkspaceEdit(edits: edits))
            for document in clean where document.isDirty { save(document) }
        }
    }

    /// A JavaScript or TypeScript file that is, or is inside, what's moving.
    @concurrent
    private nonisolated static func codeFile(in url: URL) async -> URL? {
        if ImportGraph.isCode(url.lastPathComponent) { return url }
        return FileIndex.paths(in: url).first(where: ImportGraph.isCode).map { url.appending(path: $0, directoryHint: .notDirectory) }
    }

    func duplicate(_ urls: [URL]) {
        let urls = FileOperations.outermost(urls)
        var copies: [URL] = []
        perform {
            for url in urls { copies.append(try FileOperations.duplicate(url)) }
        }
        show(copies, rereading: urls.map { $0.deletingLastPathComponent() })
    }

    /// Copies files from the clipboard into the selected folder.
    func pasteFiles(_ urls: [URL]) {
        guard let target = folderForNewItems, !urls.isEmpty else { return }
        var copies: [URL] = []
        perform {
            for url in urls { copies.append(try FileOperations.copy(url, into: target)) }
        }
        show(copies, rereading: [target])
    }

    /// Reads folders again, and selects what was just put in them.
    private func show(_ items: [URL], rereading folders: [URL]) {
        Task {
            for folder in Set(folders) { await reveal(folder) }
            if !items.isEmpty { explorerSelection = Set(items) }
        }
    }

    /// Makes a folder beside the items, moves them into it and asks for its name.
    func groupInNewFolder(_ urls: [URL]) {
        guard let parent = urls.first?.deletingLastPathComponent() else { return }
        perform {
            let group = try FileOperations.createFolder(in: parent)
            Task {
                for url in urls {
                    let destination = group.appending(path: url.lastPathComponent, directoryHint: .notDirectory)
                    await relocate(url, to: destination) { try FileOperations.move(url, into: group) }
                }
                await reveal(parent)
                explorerSelection = [group]
                renaming = group
            }
        }
    }

    /// What's waiting for a yes before it goes to the Trash.
    var trashing: [URL]?

    func askToTrash(_ urls: some Sequence<URL>) {
        let urls = FileOperations.outermost(urls)
        if !urls.isEmpty { trashing = urls }
    }

    /// Tabs with unsaved changes stay open, so the edits aren't lost.
    func moveToTrash(_ urls: [URL]) {
        perform {
            defer { show([], rereading: urls.map { $0.deletingLastPathComponent() }) }
            for url in urls {
                try FileOperations.moveToTrash(url)
                for document in documents where document.url.isInside(url) && !document.isDirty {
                    close(.file(document))
                }
            }
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = error.localizedDescription }
    }
}

extension Diagnostic {
    /// The code as written, such as `F821` or `2322` as `TS2322`.
    var codeName: String {
        switch code {
        case .string(let text): text
        case .number(let number): "TS\(Int(number))"
        default: ""
        }
    }
}
