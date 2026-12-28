import AppKit
import Observation
import SwiftUI
import Workspace

/// The lists the sidebar can show.
enum SidebarSection: String, CaseIterable, Identifiable {
    case files, search, sourceControl, problems

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .files: "Files"
        case .search: "Search"
        case .sourceControl: "Source Control"
        case .problems: "Problems"
        }
    }

    var symbol: String {
        switch self {
        case .files: "folder"
        case .search: "magnifyingglass"
        case .sourceControl: "arrow.triangle.branch"
        case .problems: "exclamationmark.triangle"
        }
    }

    /// Shown while the section has nothing in it.
    var emptyMessage: LocalizedStringResource {
        switch self {
        case .files: "No Folder Open"
        case .search: "Nothing to Search"
        case .sourceControl: "No Repository"
        case .problems: "No Problems"
        }
    }

    /// The number key that shows this section, with Control and Command.
    var shortcut: KeyEquivalent {
        switch self {
        case .files: "1"
        case .search: "2"
        case .sourceControl: "3"
        case .problems: "4"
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
    var isTerminalVisible = false
    var isOpenQuicklyVisible = false
    /// A failure to show in an alert.
    var errorMessage: String?

    init() {
        Self.registry.add(self)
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
        isAskingForTrust = !isTrusted

        // Listen first, so no change is missed while reading.
        let changes = FolderWatcher.changes(in: folder)
        root.isExpanded = true
        for await change in changes {
            await root.refresh(after: change)
            for document in tabs where change.affects(document.url.deletingLastPathComponent()) {
                await document.refreshFromDisk()
            }
        }
    }

    /// Lets go of everything, so a closed window uses no memory and its
    /// discarded edits aren't asked about when quitting.
    func windowDidClose() {
        tabs = []
        selectedID = nil
        previewID = nil
        root = nil
        folder = nil
    }

    func trustFolder() {
        guard let folder else { return }
        TrustedFolders.add(folder)
        isTrusted = true
    }

    // MARK: Tabs

    private(set) var tabs: [Document] = []
    private(set) var selectedID: Document.ID?
    /// The one tab that the next previewed file replaces.
    private(set) var previewID: Document.ID?
    /// A file with unsaved changes that's waiting for an answer.
    var closing: Document?

    var selected: Document? { selectedID.flatMap(tab(for:)) }
    var hasUnsavedChanges: Bool { tabs.contains(where: \.isDirty) }

    func tab(for id: Document.ID) -> Document? { tabs.first { $0.id == id } }

    /// Opens a file, or goes to its tab. A preview is replaced by the next
    /// one, unless it's edited or opened for real first.
    func open(_ url: URL, asPreview: Bool = false) {
        if let existing = tabs.first(where: { $0.url == url }) {
            if asPreview {
                select(existing)
            } else {
                if previewID == existing.id { previewID = nil }
                activate(existing)
            }
            return
        }
        let document = Document(url: url)
        // An edited preview becomes a normal tab.
        document.onEdit = { [weak self, weak document] in
            if let self, let document, previewID == document.id { previewID = nil }
        }
        if asPreview {
            if let index = tabs.firstIndex(where: { $0.id == previewID }), !tabs[index].isDirty {
                tabs[index] = document
            } else {
                insertAfterSelected(document)
            }
            previewID = document.id
        } else {
            insertAfterSelected(document)
            document.focusEditor()
        }
        select(document)
        Task { await document.load() }
    }

    private func insertAfterSelected(_ document: Document) {
        let index = tabs.firstIndex { $0.id == selectedID }.map { $0 + 1 } ?? tabs.endIndex
        tabs.insert(document, at: index)
    }

    func select(_ document: Document) {
        selectedID = document.id
        if explorerSelection != document.url { explorerSelection = document.url }
    }

    /// Selects a tab and puts the keyboard in its editor.
    func activate(_ document: Document) {
        select(document)
        document.focusEditor()
    }

    func select(at index: Int) {
        if tabs.indices.contains(index) { activate(tabs[index]) }
    }

    func selectNeighbor(offset: Int) {
        guard let index = tabs.firstIndex(where: { $0.id == selectedID }) else { return }
        activate(tabs[(index + offset + tabs.count) % tabs.count])
    }

    func move(_ difference: ReorderDifference<Document.ID, ReorderableSingleCollectionIdentifier>) {
        let moved = tabs.filter { difference.sources.contains($0.id) }
        var rest = tabs.filter { !difference.sources.contains($0.id) }
        switch difference.destination.position {
        case .before(let id): rest.insert(contentsOf: moved, at: rest.firstIndex { $0.id == id } ?? rest.endIndex)
        case .end: rest.append(contentsOf: moved)
        }
        tabs = rest
    }

    /// Closes a tab, asking first if it has unsaved changes.
    func requestClose(_ document: Document) {
        if document.isDirty {
            select(document)
            closing = document
        } else {
            close(document)
        }
    }

    func close(_ document: Document) {
        guard let index = tabs.firstIndex(where: { $0.id == document.id }) else { return }
        tabs.remove(at: index)
        guard selectedID == document.id else { return }
        if tabs.isEmpty {
            selectedID = nil
            explorerSelection = nil
        } else {
            activate(tabs[min(index, tabs.count - 1)])
        }
    }

    // MARK: Saving

    /// Saves a file. Returns false if it's still unsaved, because of an error
    /// or because the file changed on disk.
    @discardableResult
    func save(_ document: Document, overwriting: Bool = false) -> Bool {
        do {
            let isSaved = try document.save(overwriting: overwriting)
            if !isSaved { select(document) }
            return isSaved
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Stops at the first file that can't be saved.
    @discardableResult
    func saveAll() -> Bool {
        tabs.filter(\.isDirty).allSatisfy { save($0) }
    }

    // MARK: Explorer

    var explorerSelection: URL?
    /// The file whose name is being edited.
    var renaming: URL?

    func explorerDidSelect(_ url: URL) {
        guard selected?.url != url, isFile(url) else { return }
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
            for document in tabs where document.url.isInside(url) {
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
            for document in tabs where document.url.isInside(url) && !document.isDirty { close(document) }
            Task { await reveal(url.deletingLastPathComponent()) }
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = error.localizedDescription }
    }
}
