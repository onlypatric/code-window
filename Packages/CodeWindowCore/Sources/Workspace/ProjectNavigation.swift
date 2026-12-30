import Foundation

/// Telling apart and moving between the many similarly named files of a web
/// project. Paths are relative to the project.
public enum ProjectNavigation {
    // MARK: Telling files apart

    /// Names that say nothing without their folder.
    private static let commonNames: Set<String> = [
        "index", "page", "layout", "route", "types", "helpers", "utils", "constants", "loading", "error", "styles",
    ]
    /// Folders that don't say what the file is about either.
    private static let commonFolders: Set<String> = [
        "_components", "_api", "_server", "_contracts", "_context", "components", "common", "__tests__", "api", "edit", "new", "app", "src",
    ]

    /// What to write beside each file's name: nothing for a name that's enough,
    /// else the folders that make it clear, and more of them if two still match.
    public static func hints(for paths: [String]) -> [String: String] {
        let all = Set(paths)
        var names: [String: Int] = [:]
        for path in all { names[(path as NSString).lastPathComponent, default: 0] += 1 }

        var hints: [String: String] = [:], depth: [String: Int] = [:]
        let needing = all.filter { path in
            let name = (path as NSString).lastPathComponent
            return names[name]! > 1 || commonNames.contains(String(name.prefix { $0 != "." }))
        }
        func hint(_ path: String, _ count: Int) -> String {
            path.split(separator: "/").dropLast().suffix(count).joined(separator: "/")
        }
        for path in needing {
            let folders = path.split(separator: "/").dropLast()
            var count = 0
            // Up to the first folder that means something.
            for folder in folders.reversed() {
                count += 1
                if !commonFolders.contains(String(folder)), !folder.hasPrefix("["), !folder.hasPrefix("(") { break }
            }
            depth[path] = count
        }
        while true {
            for path in needing { hints[path] = hint(path, depth[path]!) }
            let same = Dictionary(grouping: needing) { ($0 as NSString).lastPathComponent + " " + hints[$0]! }.values.filter { $0.count > 1 }
            var grew = false
            for group in same {
                for path in group where depth[path]! < path.split(separator: "/").count - 1 {
                    depth[path]! += 1
                    grew = true
                }
            }
            if !grew { return hints.filter { !$0.value.isEmpty } }
        }
    }

    // MARK: Related files

    public struct Related: Equatable, Sendable {
        public enum Role: String, Sendable {
            case test = "Test", subject = "Tested by this", route = "Route", sibling = "Same topic",
                 importer = "Imports this", imported = "Imported here", readme = "Readme"
        }
        public let path: String
        public let role: Role
    }

    /// Folders that sort files by layer, not by what they're about. Two files
    /// whose other folders match belong to the same topic, such as
    /// `app/shop/_server/cart` and `ui/shop/_components/cart`.
    private static let layers: Set<String> = ["app", "ui", "src", "_components", "_api", "_server", "_contracts", "_context", "__tests__"]

    private static func topic(_ path: String) -> [Substring] {
        path.split(separator: "/").dropLast().filter { !layers.contains(String($0)) }
    }

    private static func isTest(_ path: String) -> Bool {
        path.contains("/__tests__/") || (path as NSString).lastPathComponent.contains(/\.(test|spec)\./)
    }

    /// `cart` for `cart.test.ts`, and the folder's name for an `index.tsx`.
    private static func subjectName(_ path: String) -> String {
        let name = String((path as NSString).lastPathComponent.prefix { $0 != "." })
        guard name == "index" else { return name }
        let folder = (path as NSString).deletingLastPathComponent
        return (folder as NSString).lastPathComponent
    }

    /// The files that belong with one, the closest kinds first.
    public static func related(to path: String, among paths: [String], graph: ImportGraph?) -> [Related] {
        var found: [Related] = [], seen: Set<String> = [path]
        func add(_ other: String, _ role: Related.Role) {
            if seen.insert(other).inserted { found.append(Related(path: other, role: role)) }
        }
        let code = paths.filter { ImportGraph.isCode($0) && !$0.split(separator: "/").contains("node_modules") }
        let importers = graph?.importers[path] ?? [], imports = graph?.imports[path]?.map(\.path) ?? []

        // Its test, or what it tests.
        let name = subjectName(path), own = topic(path)
        if isTest(path) {
            for other in imports where !isTest(other) && subjectName(other) == name { add(other, .subject) }
            for other in code where !isTest(other) && subjectName(other) == name && topic(other) == own { add(other, .subject) }
        } else {
            for other in importers where isTest(other) { add(other, .test) }
            for other in code where isTest(other) && subjectName(other) == name && topic(other) == own { add(other, .test) }
        }
        // The pages that end up showing it.
        for route in (graph?.routes(using: path) ?? []).prefix(6) { add(route.path, .route) }
        if !own.isEmpty {
            for other in code.filter({ topic($0) == own && !isTest($0) }).sorted().prefix(20) { add(other, .sibling) }
        }
        for other in importers.sorted().prefix(30) { add(other, isTest(other) ? .test : .importer) }
        for other in imports.sorted().prefix(30) { add(other, .imported) }
        // The nearest readme, which in a large project says what this is for.
        let known = Set(paths)
        var folder = (path as NSString).deletingLastPathComponent
        while !folder.isEmpty {
            if known.contains(folder + "/README.md") {
                add(folder + "/README.md", .readme)
                break
            }
            folder = (folder as NSString).deletingLastPathComponent
        }
        return found
    }

    // MARK: Routes

    /// The page or API route that serves an address written in code, such as
    /// `/shop/${id}/edit?tab=a`.
    public static func file(serving address: String, routes: [ImportGraph.Route]) -> String? {
        let clean = address.replacing(/\$\{[^}]*\}/, with: "*").prefix { $0 != "?" && $0 != "#" }
        guard clean.hasPrefix("/"), !clean.hasPrefix("//") else { return nil }
        let asked = clean.split(separator: "/")
        var best: (score: Int, path: String)?
        for route in routes {
            let name = ((route.path as NSString).lastPathComponent as NSString).deletingPathExtension
            guard ["page", "route"].contains(name) || route.path.split(separator: "/").contains("pages") else { continue }
            let parts = route.address.split(separator: "/")
            var score = 0, index = 0, matched = true
            for part in parts {
                if part.hasPrefix("[..."), index <= asked.count { index = asked.count; break }
                if part.hasPrefix("[[..."), index <= asked.count { index = asked.count; break }
                guard index < asked.count else { matched = false; break }
                // A written word matches itself better than a slot does.
                if part == asked[index] { score += 3 }
                else if part.hasPrefix("["), asked[index] == "*" { score += 2 }
                else if part.hasPrefix("[") { score += 1 }
                else { matched = false; break }
                index += 1
            }
            if matched, index == asked.count, score > (best?.score ?? -1) { best = (score, route.path) }
        }
        return best?.path
    }

    // MARK: Tests

    /// The name of the Vitest or Jest test or group around a line, counted
    /// from 0.
    public static func testName(at line: Int, in text: String) -> String? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard !lines.isEmpty else { return nil }
        var limit = Int.max
        for index in stride(from: min(max(line, 0), lines.count - 1), through: 0, by: -1) {
            let code = lines[index].drop { $0 == " " || $0 == "\t" }
            let indent = lines[index].count - code.count
            guard !code.isEmpty, indent < limit || index == line else { continue }
            if let match = code.prefixMatch(of: /(?:it|test|describe)(?:\.\w+)*\(\s*(?:"([^"]*)"|'([^']*)'|`([^`$]*)`)/) {
                return String(match.1 ?? match.2 ?? match.3 ?? "")
            }
            if !code.hasPrefix(")"), !code.hasPrefix("}") { limit = min(limit, indent) }
        }
        return nil
    }
}
