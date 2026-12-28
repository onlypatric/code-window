import AppKit
import Observation
import SwiftUI
import Syntax
import Workspace

/// The lists the sidebar can show.
enum SidebarSection: String, CaseIterable, Identifiable {
    case files, search, problems

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .files: "Files"
        case .search: "Search"
        case .problems: "Problems"
        }
    }

    var symbol: String {
        switch self {
        case .files: "folder"
        case .search: "magnifyingglass"
        case .problems: "exclamationmark.triangle"
        }
    }

    /// Shown while the section has nothing in it.
    var emptyMessage: LocalizedStringResource {
        switch self {
        case .files: "No Folder Open"
        case .search: "Nothing to Search"
        case .problems: "No Problems"
        }
    }

    /// The number key that shows this section, with Control and Command.
    var shortcut: KeyEquivalent {
        switch self {
        case .files: "1"
        case .search: "2"
        case .problems: "3"
        }
    }
}

/// What one window shows: a folder, its open files and its panels.
@Observable
final class WindowModel {
    /// Every open window, for saving on quit and applying settings.
    static var all: [WindowModel] { registry.allObjects }
    private static let registry = NSHashTable<WindowModel>.weakObjects()

    var sidebarSection = SidebarSection.files
    var columnVisibility = NavigationSplitViewVisibility.automatic
    var isOpenQuicklyVisible = false
    /// A failure to show in an alert.
    var errorMessage: String?

    init() {
        Self.registry.add(self)
    }

    let search = SearchModel()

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

    var title: String { folder?.lastPathComponent ?? String(localized: "Code Window") }

    /// Shows a folder and follows its changes until the task is cancelled.
    func follow(_ url: URL?) async {
        guard let url else { return }
        let folder = url.resolvedFolder
        let root = FileNode(item: FileItem(url: folder, isDirectory: true))
        self.folder = folder
        self.root = root
        isTrusted = TrustedFolders.contains(folder)
        if isTrusted { startGit() }
        isAskingForTrust = !isTrusted

        // Listen first, so no change is missed while reading.
        let changes = FolderWatcher.changes(in: folder)
        root.isExpanded = true
        for await change in changes {
            await root.refresh(after: change)
            git?.refresh()
            search.filesDidChange()
            for document in documents where change.affects(document.url.deletingLastPathComponent()) {
                await document.refreshFromDisk()
            }
        }
    }

    /// Lets go of everything, so a closed window uses no memory and its
    /// discarded edits aren't asked about when quitting.
    func windowDidClose() {
        for session in tabs.compactMap(\.terminal) { session.terminate() }
        git?.stop()
        git = nil
        tabs = []
        selectedID = nil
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

    // MARK: Git

    /// Follows the folder's repository, once the folder is trusted.
    private(set) var git: GitModel?

    private func startGit() {
        guard git == nil, let folder else { return }
        let model = GitModel(folder: folder)
        model.runInTerminal = { [weak self] in self?.newTerminal(running: $0) }
        model.saveOpenFiles = { [weak self] in self?.saveAll() ?? true }
        git = model
        model.start()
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

    // MARK: Tabs

    private(set) var tabs: [Tab] = []
    private(set) var selectedID: Tab.ID?
    /// The one tab that the next previewed file replaces.
    private(set) var previewID: Tab.ID?
    /// The tab that should get the keyboard as soon as it's on screen.
    @ObservationIgnored private var focusID: Tab.ID?
    /// The last tab of each kind, for switching between code and terminal.
    @ObservationIgnored private var lastFileID: Tab.ID?
    @ObservationIgnored private var lastTerminalID: Tab.ID?
    /// A tab that's waiting for an answer before it closes.
    var closing: Tab?

    var selected: Tab? { selectedID.flatMap(tab(for:)) }
    var selectedDocument: Document? { selected?.document }
    var documents: [Document] { tabs.compactMap(\.document) }
    var hasUnsavedChanges: Bool { documents.contains(where: \.isDirty) }
    var hasRunningCommands: Bool { tabs.contains { $0.terminal?.runningCommand != nil } }

    func tab(for id: Tab.ID) -> Tab? { tabs.first { $0.id == id } }

    /// Opens a file, or goes to its tab. A preview is replaced by the next
    /// one, unless it's edited or opened for real first.
    ///
    /// - Parameter showing: Text to select and scroll to.
    func open(_ url: URL, asPreview: Bool = false, mayBeNew: Bool = false, showing range: NSRange? = nil) {
        if let existing = tabs.first(where: { $0.document?.url == url }) {
            if let range { existing.document?.show(range) }
            if asPreview {
                select(existing)
            } else {
                if previewID == existing.id { previewID = nil }
                activate(existing)
            }
            return
        }
        let document = Document(url: url, mayBeNew: mayBeNew)
        if let range { document.show(range) }
        // An edited preview becomes a normal tab.
        document.onEdit = { [weak self, weak document] in
            if let self, let document, previewID == document.id { previewID = nil }
        }
        let tab = Tab.file(document)
        if asPreview {
            if let index = tabs.firstIndex(where: { $0.id == previewID }), tabs[index].document?.isDirty != true {
                tabs[index] = tab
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

    /// Opens a terminal in a folder, or in the workspace, and then may run a
    /// command in it.
    func newTerminal(in directory: URL? = nil, running command: String? = nil) {
        whenTrusted { [self] in
            let session = TerminalSession(directory: directory ?? folder ?? .homeDirectory)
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
        let index = tabs.firstIndex { $0.id == selectedID }.map { $0 + 1 } ?? tabs.endIndex
        tabs.insert(tab, at: index)
    }

    func select(_ tab: Tab) {
        selectedID = tab.id
        switch tab {
        case .file: lastFileID = tab.id
        case .terminal: lastTerminalID = tab.id
        case .git: break
        }
        let url = tab.document?.url
        if explorerSelection != url { explorerSelection = url }
    }

    /// Selects a tab and puts the keyboard in it.
    func activate(_ tab: Tab) {
        select(tab)
        focusID = tab.takeKeyboard() ? nil : tab.id
    }

    /// Called when a tab's view has just been placed on screen.
    func tabDidAppear(_ id: Tab.ID) {
        if focusID == id, let tab = tab(for: id), tab.takeKeyboard() { focusID = nil }
    }

    func select(at index: Int) {
        if tabs.indices.contains(index) { activate(tabs[index]) }
    }

    func selectNeighbor(offset: Int) {
        guard let index = tabs.firstIndex(where: { $0.id == selectedID }) else { return }
        activate(tabs[(index + offset + tabs.count) % tabs.count])
    }

    func move(_ difference: ReorderDifference<Tab.ID, ReorderableSingleCollectionIdentifier>) {
        let moved = tabs.filter { difference.sources.contains($0.id) }
        var rest = tabs.filter { !difference.sources.contains($0.id) }
        switch difference.destination.position {
        case .before(let id): rest.insert(contentsOf: moved, at: rest.firstIndex { $0.id == id } ?? rest.endIndex)
        case .end: rest.append(contentsOf: moved)
        }
        tabs = rest
    }

    /// Closes a tab, asking first if that would lose edits or stop a program.
    func requestClose(_ tab: Tab) {
        let needsAnswer = switch tab {
        case .file(let document): document.isDirty
        case .terminal(let session): session.isBusy
        case .git: false
        }
        if needsAnswer {
            select(tab)
            closing = tab
        } else {
            close(tab)
        }
    }

    func close(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tab.terminal?.terminate()
        tabs.remove(at: index)
        guard selectedID == tab.id else { return }
        if tabs.isEmpty {
            selectedID = nil
            explorerSelection = nil
        } else {
            activate(tabs[min(index, tabs.count - 1)])
        }
    }

    // MARK: Running

    /// Whether the selected file can be run.
    var canRun: Bool { selectedDocument?.language == .shell && selectedDocument?.state == .ready }

    /// Saves the selected script and runs it in a terminal, reusing one that
    /// has nothing to do.
    func runSelected() {
        guard canRun, let document = selectedDocument, !document.isDirty || save(document) else { return }
        whenTrusted { [self] in
            let last = lastTerminalID.flatMap(tab(for:))
            let idle = ([last].compactMap { $0 } + tabs).first { $0.terminal?.acceptsCommand == true }
            let directory = idle?.terminal?.directory ?? folder ?? document.url.deletingLastPathComponent()
            let command = ShellCommand.run(
                script: document.url, from: directory, firstLine: document.editor?.firstLine ?? "",
                isExecutable: FileManager.default.isExecutableFile(atPath: document.url.plainPath))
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
    @discardableResult
    func save(_ document: Document, overwriting: Bool = false) -> Bool {
        do {
            let isSaved = try document.save(overwriting: overwriting)
            if !isSaved { select(.file(document)) }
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

    var explorerSelection: URL?
    /// The file whose name is being edited.
    var renaming: URL?

    func explorerDidSelect(_ url: URL) {
        guard selectedDocument?.url != url, isFile(url) else { return }
        open(url, asPreview: true)
    }

    private func isFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.plainPath, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    /// Where a new file goes: the selected folder, or the selected file's.
    var folderForNewItems: URL? {
        guard let url = explorerSelection, let folder, url.isInside(folder) else { return folder }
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
        guard let name else { return }
        perform {
            let newURL = try FileOperations.rename(url, to: name)
            guard newURL != url else { return }
            for document in documents where document.url.isInside(url) {
                let rest = document.url.plainPath.dropFirst(url.plainPath.count)
                document.fileDidMove(to: URL(filePath: newURL.plainPath + rest, directoryHint: .notDirectory))
            }
            Task {
                await reveal(url.deletingLastPathComponent())
                explorerSelection = newURL
            }
        }
    }

    func duplicate(_ url: URL) {
        perform {
            _ = try FileOperations.duplicate(url)
            Task { await reveal(url.deletingLastPathComponent()) }
        }
    }

    /// Tabs with unsaved changes stay open, so the edits aren't lost.
    func moveToTrash(_ url: URL) {
        perform {
            try FileOperations.moveToTrash(url)
            for document in documents where document.url.isInside(url) && !document.isDirty {
                close(.file(document))
            }
            Task { await reveal(url.deletingLastPathComponent()) }
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = error.localizedDescription }
    }
}
