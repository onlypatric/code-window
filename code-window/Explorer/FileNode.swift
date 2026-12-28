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

    init(item: FileItem) {
        self.item = item
    }

    /// Reads the folder again, keeping the rows (and open folders) that are
    /// still there.
    func load() async {
        guard item.isDirectory else { return }
        let items = await Self.contents(of: item.url)
        let old = Dictionary((children ?? []).map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
        let new = items.map { old[$0] ?? FileNode(item: $0) }
        if new.map(\.item) != children?.map(\.item) { children = new }
    }

    @concurrent
    private nonisolated static func contents(of folder: URL) async -> [FileItem] {
        (try? FileItem.contents(of: folder)) ?? []
    }

    /// Reads again the folders that changed, among those already read.
    func refresh(after changes: FolderChanges) async {
        guard children != nil else { return }
        if changes.affects(item.url) { await load() }
        for child in children ?? [] { await child.refresh(after: changes) }
    }
}
