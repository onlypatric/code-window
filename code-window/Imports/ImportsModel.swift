import Foundation
import Observation
import Synchronization
import Syntax
import Workspace

/// The import graph of one window. It's only built once it's looked at.
@Observable
final class ImportsModel {
    private(set) var graph: ImportGraph?
    private(set) var isBuilding = false

    @ObservationIgnored private var isStale = true
    /// What each file imports, so only changed files are read again.
    @ObservationIgnored private let cache = ImportCache()

    /// Reads the project, unless the graph is up to date.
    func update(root: URL, paths: () async -> [String]) async {
        guard isStale, !isBuilding else { return }
        isBuilding = true
        // Changes made while reading make it stale again.
        while isStale, !Task.isCancelled {
            isStale = false
            graph = await Self.build(root: root, paths: await paths(), cache: cache)
        }
        isBuilding = false
    }

    func filesDidChange() {
        isStale = true
        changes += 1
    }

    /// Counts changes, so a visible list knows to update.
    private(set) var changes = 0

    @concurrent
    private nonisolated static func build(root: URL, paths: [String], cache: ImportCache) async -> ImportGraph {
        ImportGraph(root: root, paths: paths) { path in cache.references(in: root.appending(path: path), path: path) }
    }
}

private nonisolated final class ImportCache: Sendable {
    private struct Entry {
        var modified: Date
        var size: Int
        var references: [ImportGraph.Reference]
    }

    private let entries = Mutex<[String: Entry]>([:])

    func references(in url: URL, path: String) -> [ImportGraph.Reference] {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let modified = values.contentModificationDate, let size = values.fileSize,
              // Bundles and other generated files.
              size < 1_000_000
        else { return [] }
        if let entry = entries.withLock({ $0[url.path] }), entry.modified == modified, entry.size == size {
            return entry.references
        }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let references = ImportScanner.imports(in: text, fileName: path).map {
            ImportGraph.Reference(specifier: $0.specifier, isTypeOnly: $0.isTypeOnly, line: $0.line)
        }
        entries.withLock { $0[url.path] = Entry(modified: modified, size: size, references: references) }
        return references
    }
}
