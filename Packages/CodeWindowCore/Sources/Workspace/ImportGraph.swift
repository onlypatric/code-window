import Foundation
import Synchronization

/// Which files of a web project import which. Packages from outside the
/// project are left out. Paths are relative to the project.
public struct ImportGraph: Sendable {
    /// An import as written in a file.
    public struct Reference: Sendable, Equatable {
        public let specifier: String
        public let isTypeOnly: Bool
        public let line: Int

        public init(specifier: String, isTypeOnly: Bool = false, line: Int = 0) {
            self.specifier = specifier
            self.isTypeOnly = isTypeOnly
            self.line = line
        }
    }

    /// An import of another file of the project.
    public struct Link: Sendable, Equatable {
        public let path: String
        public let isTypeOnly: Bool
        public let line: Int
    }

    /// An import that should lead to a file but doesn't.
    public struct Missing: Sendable, Equatable {
        public let file: String
        public let specifier: String
        public let line: Int
    }

    public struct Route: Sendable, Equatable {
        /// The address, such as `/blog/[slug]`.
        public let address: String
        public let path: String

        public init(address: String, path: String) {
            self.address = address
            self.path = path
        }
    }

    public private(set) var imports: [String: [Link]] = [:]
    public private(set) var importers: [String: [String]] = [:]
    /// Where each file's imports lead, by how they're written.
    public private(set) var targets: [String: [String: String]] = [:]
    /// Files that a tool starts or a framework loads, so what they export is used.
    public private(set) var entries: Set<String> = []
    public private(set) var missing: [Missing] = []
    /// Pages, layouts and API routes of a Next.js app.
    public private(set) var routes: [Route] = []
    /// Code that nothing imports and no tool is known to start.
    public private(set) var unused: [String] = []
    /// Groups of files that import each other in a circle.
    public private(set) var cycles: [[String]] = []

    private static let codeExtensions = ["ts", "tsx", "js", "jsx", "mjs", "cjs", "mts", "cts"]
    private static let skippedFolders: Set<String> = ["node_modules", ".next", "dist", "coverage", ".turbo", ".vercel", "out"]

    public static func isCode(_ path: String) -> Bool { codeExtensions.contains((path as NSString).pathExtension.lowercased()) }

    /// - Parameters:
    ///   - paths: Every file of the project.
    ///   - references: What a file imports. Called on several threads at once.
    public init(root: URL, paths: [String], references: @Sendable (String) -> [Reference]) {
        let known = Set(paths.filter { $0.split(separator: "/").allSatisfy { !Self.skippedFolders.contains(String($0)) } })
        let code = known.filter(Self.isCode).sorted()

        let found = Mutex([[Reference]](repeating: [], count: code.count))
        DispatchQueue.concurrentPerform(iterations: code.count) { index in
            let result = references(code[index])
            found.withLock { $0[index] = result }
        }

        var resolver = Resolver(root: root, known: known)
        for (file, references) in zip(code, found.withLock { $0 }) {
            var links: [Link] = []
            for reference in references {
                switch resolver.resolve(reference.specifier, from: file) {
                case .file(let target):
                    targets[file, default: [:]][reference.specifier] = target
                    guard target != file, !links.contains(where: { $0.path == target }) else { continue }
                    links.append(Link(path: target, isTypeOnly: reference.isTypeOnly, line: reference.line))
                    importers[target, default: []].append(file)
                case .missing:
                    missing.append(Missing(file: file, specifier: reference.specifier, line: reference.line))
                case .outside:
                    break
                }
            }
            imports[file] = links
        }

        let packages = known.filter { ($0 as NSString).lastPathComponent == "package.json" }
            .map { ($0 as NSString).deletingLastPathComponent }
        var roots = Set(packages)
        roots.insert("")
        var started: Set<String> = []
        for file in code {
            if let route = Self.route(file, appRoots: roots) { routes.append(route) }
            if Self.isStartedByTools(file, appRoots: roots) { started.insert(file) }
        }
        entries = started.union(routes.map(\.path))
        routes.sort { ($0.address, $0.path) < ($1.address, $1.path) }
        let pages = Set(routes.map(\.path))
        let candidates = code.filter { importers[$0] == nil && !pages.contains($0) && !started.contains($0) }
        let named = Self.namedInSettings(candidates, known: known, root: root)
        unused = candidates.filter { !named.contains($0) }
        cycles = Self.cycles(in: imports, files: code)
    }

    /// The routes that end up using a file, directly or through other files.
    public func routes(using path: String) -> [Route] {
        var seen: Set<String> = [path], queue = [path]
        while let file = queue.popLast() {
            for importer in importers[file] ?? [] where seen.insert(importer).inserted { queue.append(importer) }
        }
        return routes.filter { seen.contains($0.path) }
    }

    /// Files that a configuration names, such as a test setup, are used even
    /// though nothing imports them.
    private static func namedInSettings(_ files: [String], known: Set<String>, root: URL) -> Set<String> {
        var found: Set<String> = []
        for setting in known {
            let name = (setting as NSString).lastPathComponent
            guard name == "package.json" || name.contains(".config.") || name.hasPrefix("tsconfig"),
                  let text = try? String(contentsOf: root.appending(path: setting), encoding: .utf8)
            else { continue }
            // Paths in it are meant from its own folder.
            let folder = (setting as NSString).deletingLastPathComponent
            let prefix = folder.isEmpty ? "" : folder + "/"
            for file in files where file.hasPrefix(prefix) && !found.contains(file) {
                let path = String(file.dropFirst(prefix.count)), bare = (path as NSString).deletingPathExtension
                let named = [path, bare].contains { written in
                    ["\"", "'", "`", "./", " "].contains { text.contains($0 + written + "\"") || text.contains($0 + written + "'") }
                }
                if named { found.insert(file) }
            }
        }
        return found
    }

    /// Names that a file exports and nothing imports, for each file that is
    /// imported at all. `modules` says what each file takes from others.
    public func unusedExports(
        _ modules: [String: (exports: [(name: String, line: Int)], uses: [String: Set<String>])]
    ) -> [(path: String, name: String, line: Int)] {
        var taken: [String: Set<String>] = [:]
        for (file, module) in modules {
            for (specifier, names) in module.uses {
                if let target = targets[file]?[specifier] { taken[target, default: []].formUnion(names) }
            }
        }
        return modules.keys.sorted().flatMap { file -> [(String, String, Int)] in
            guard importers[file] != nil, !entries.contains(file), !file.hasSuffix(".d.ts") else { return [] }
            let used = taken[file] ?? []
            guard !used.contains("*") else { return [] }
            return modules[file]!.exports.filter { !used.contains($0.name) }.map { (file, $0.name, $0.line) }
        }
    }

    // MARK: Next.js

    /// What follows `app/` or `pages/`, if the file is in that folder of an app.
    private static func inside(_ folder: String, _ path: String, appRoots: Set<String>) -> [String]? {
        let parts = path.split(separator: "/").map(String.init)
        guard let index = parts.firstIndex(of: folder) else { return nil }
        var above = Array(parts[..<index])
        if above.last == "src" { above.removeLast() }
        return appRoots.contains(above.joined(separator: "/")) ? Array(parts[(index + 1)...]) : nil
    }

    private static let appFiles: Set<String> = [
        "page", "layout", "route", "template", "loading", "error", "not-found", "default", "global-error",
        "sitemap", "robots", "manifest", "icon", "apple-icon", "opengraph-image", "twitter-image",
    ]

    private static func route(_ path: String, appRoots: Set<String>) -> Route? {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var parts: [String]
        if let rest = inside("app", path, appRoots: appRoots), appFiles.contains(name) {
            // Folders in parentheses group files without being in the address.
            parts = rest.dropLast().filter { !$0.hasPrefix("(") && !$0.hasPrefix("@") }
        } else if let rest = inside("pages", path, appRoots: appRoots) {
            parts = rest.dropLast() + (name == "index" ? [] : [name])
        } else {
            return nil
        }
        return Route(address: "/" + parts.joined(separator: "/"), path: path)
    }

    private static func isStartedByTools(_ path: String, appRoots: Set<String>) -> Bool {
        let name = (path as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension
        if name.hasSuffix(".d.ts") || name.hasPrefix(".") || name.contains(".config.") { return true }
        if [".test", ".spec", ".stories", ".setup"].contains(where: stem.hasSuffix) { return true }
        if path.split(separator: "/").contains(where: { ["__tests__", "__mocks__", "scripts"].contains($0) }) { return true }
        guard ["middleware", "proxy", "instrumentation", "instrumentation-client", "mdx-components"].contains(stem) else { return false }
        var above = path.split(separator: "/").dropLast().map(String.init)
        if above.last == "src" { above.removeLast() }
        return appRoots.contains(above.joined(separator: "/"))
    }

    // MARK: Circles

    /// Tarjan's strongly connected components, without recursion. Imports of
    /// types only don't count, since they're gone when the code runs.
    private static func cycles(in imports: [String: [Link]], files: [String]) -> [[String]] {
        var index: [String: Int] = [:], low: [String: Int] = [:]
        var stack: [String] = [], onStack: Set<String> = [], result: [[String]] = []
        for start in files where index[start] == nil {
            var work: [(file: String, next: Int)] = [(start, 0)]
            while let (file, next) = work.last {
                if next == 0 {
                    index[file] = index.count
                    low[file] = index[file]
                    stack.append(file)
                    onStack.insert(file)
                }
                let links = imports[file] ?? []
                if next < links.count {
                    work[work.count - 1].next += 1
                    let link = links[next]
                    if link.isTypeOnly || !isCode(link.path) { continue }
                    if index[link.path] == nil {
                        work.append((link.path, 0))
                    } else if onStack.contains(link.path) {
                        low[file] = min(low[file]!, index[link.path]!)
                    }
                    continue
                }
                work.removeLast()
                if let parent = work.last?.file { low[parent] = min(low[parent]!, low[file]!) }
                guard low[file] == index[file] else { continue }
                var group: [String] = []
                while let member = stack.popLast() {
                    onStack.remove(member)
                    group.append(member)
                    if member == file { break }
                }
                if group.count > 1 { result.append(group.sorted()) }
            }
        }
        return result.sorted { ($0.count, $0[0]) < ($1.count, $1[0]) }
    }
}
