import Foundation
import Observation
import Workspace

/// One row of the file explorer. Folders read their contents only when
/// they're opened.
@Observable
final class FileNode: Identifiable {
    let item: FileItem
    /// Nil until the folder is opened for the first time.
    private(set) var children: [FileNode]?
    var isExpanded = false {
        didSet {
            if isExpanded, children == nil { Task { await load() } }
        }
    }

    var id: URL { item.url }

    /// Opens the folders on the way to a file, so its row exists. Returns the
    /// row's own URL, which may be spelled unlike the one asked for.
    @discardableResult
    func reveal(_ url: URL) async -> URL? {
        guard url.isInside(item.url) else { return nil }
        if children == nil { await load() }
        isExpanded = true
        if let file = children?.first(where: { $0.item.url.plainPath == url.plainPath }) { return file.item.url }
        return await children?.first { $0.item.isDirectory && url.isInside($0.item.url) }?.reveal(url)
    }

    /// Which names are left out, shared by the whole tree.
    final class Filter {
        var hidden = FileItem.namesHiddenByDefault
    }
    let filter: Filter

    init(item: FileItem, filter: Filter = Filter()) {
        self.item = item
        self.filter = filter
    }

    /// Reads every folder already read again.
    func refreshAll() async {
        guard children != nil else { return }
        await load()
        for child in children ?? [] { await child.refreshAll() }
    }

    /// The first read of the top folder, without waiting a turn.
    func loadNow() {
        guard children == nil else { return }
        children = ((try? FileItem.contents(of: item.url, hiding: filter.hidden)) ?? []).map { FileNode(item: $0, filter: filter) }
    }

    /// Reads the folder again, keeping the rows (and open folders) that are
    /// still there.
    func load() async {
        guard item.isDirectory else { return }
        let items = await Self.contents(of: item.url, hiding: filter.hidden)
        let old = Dictionary((children ?? []).map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
        let new = items.map { old[$0] ?? FileNode(item: $0, filter: filter) }
        if new.map(\.item) != children?.map(\.item) { children = new }
    }

    @concurrent
    private nonisolated static func contents(of folder: URL, hiding: Set<String>) async -> [FileItem] {
        (try? FileItem.contents(of: folder, hiding: hiding)) ?? []
    }

    /// Reads again the folders that changed, among those already read.
    func refresh(after changes: FolderChanges) async {
        guard children != nil else { return }
        if changes.affects(item.url) { await load() }
        for child in children ?? [] { await child.refresh(after: changes) }
    }
}
