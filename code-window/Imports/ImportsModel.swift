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
        unusedExports = nil
        isStale = true
        changes += 1
    }

    /// Exports nothing takes, once asked for.
    private(set) var unusedExports: [UnusedExport]?
    private(set) var isFindingExports = false

    struct UnusedExport: Hashable, Sendable {
        let path: String
        let name: String
        let line: Int
        /// The file itself uses it, so only the `export` is needless.
        var isUsedInside = false
    }

    func findUnusedExports(root: URL) async {
        guard let graph, !isFindingExports else { return }
        isFindingExports = true
        unusedExports = await Self.exports(root: root, graph: graph)
        isFindingExports = false
    }

    @concurrent
    private nonisolated static func exports(root: URL, graph: ImportGraph) async -> [UnusedExport] {
        var modules: [String: (exports: [(name: String, line: Int)], uses: [String: Set<String>])] = [:]
        for path in graph.imports.keys {
            guard let text = try? String(contentsOf: root.appending(path: path), encoding: .utf8), text.utf8.count < 1_000_000 else { continue }
            let module = ExportScanner.scan(text, fileName: path)
            modules[path] = (module.exports.map { ($0.name, $0.line) }, module.uses)
        }
        var texts: [String: String] = [:]
        return graph.unusedExports(modules).map { found in
            let text = texts[found.path] ?? (try? String(contentsOf: root.appending(path: found.path), encoding: .utf8)) ?? ""
            texts[found.path] = text
            let uses = text.split { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == "$") }.count { $0 == found.name }
            return UnusedExport(path: found.path, name: found.name, line: found.line, isUsedInside: uses > 1)
        }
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
