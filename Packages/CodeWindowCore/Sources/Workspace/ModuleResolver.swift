import Foundation

extension ImportGraph {
    enum Resolution: Equatable {
        case file(String)
        case missing
        /// A package, or something else that isn't part of the project.
        case outside
    }

    /// Finds the file an import means, the way TypeScript and Next.js do.
    struct Resolver {
        let root: URL
        let known: Set<String>
        /// The settings that apply in each folder.
        private var settings: [String: Settings] = [:]

        struct Settings {
            /// Where bare names are looked for.
            var base: String?
            /// Aliases such as `@/*`, the most specific first.
            var aliases: [(prefix: String, suffix: String, isExact: Bool, targets: [String])] = []
        }

        /// The project's own packages, by name, with their folder and entry.
        private var packages: [String: (folder: String, entry: String?)]?

        /// `@scope/name` or `name/part` of a package that lives in the project.
        private mutating func inPackages(_ name: String) -> String? {
            if packages == nil {
                packages = [:]
                for file in known where (file as NSString).lastPathComponent == "package.json" && file.contains("/") {
                    guard let data = try? Data(contentsOf: root.appending(path: file)),
                          let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                          let own = json["name"] as? String else { continue }
                    let exports = json["exports"]
                    let main = (exports as? [String: Any])?["."] as? String ?? exports as? String
                    packages?[own] = ((file as NSString).deletingLastPathComponent,
                                      main ?? json["types"] as? String ?? json["main"] as? String)
                }
            }
            guard let (own, package) = packages?.first(where: { name == $0.key || name.hasPrefix($0.key + "/") }) else { return nil }
            let rest = String(name.dropFirst(own.count).drop { $0 == "/" })
            let tries = rest.isEmpty
                ? [package.entry.flatMap { Self.join(package.folder, $0) }, package.folder + "/src/index", package.folder + "/index"]
                : [package.folder + "/" + rest, package.folder + "/src/" + rest]
            for path in tries.compactMap({ $0 }) {
                if let found = find(path) { return found }
            }
            return nil
        }

        init(root: URL, known: Set<String>) {
            self.root = root
            self.known = known
        }

        mutating func resolve(_ specifier: String, from file: String) -> Resolution {
            // Such as `?raw` after an asset.
            let name = String(specifier.prefix { $0 != "?" })
            let folder = (file as NSString).deletingLastPathComponent
            if name == "." || name == ".." || name.hasPrefix("./") || name.hasPrefix("../") {
                guard let path = Self.join(folder, name) else { return .outside }
                if let found = find(path) { return .file(found) }
                // Generated files may be left out of the list but be there.
                let url = root.appending(path: path)
                return FileManager.default.fileExists(atPath: url.plainPath) ? .outside : .missing
            }
            let settings = settings(for: folder)
            for alias in settings.aliases {
                guard alias.isExact ? name == alias.prefix
                    : name.count >= alias.prefix.count + alias.suffix.count && name.hasPrefix(alias.prefix) && name.hasSuffix(alias.suffix)
                else { continue }
                let middle = alias.isExact ? "" : String(name.dropFirst(alias.prefix.count).dropLast(alias.suffix.count))
                for target in alias.targets {
                    if let found = find(target.replacingOccurrences(of: "*", with: middle)) { return .file(found) }
                }
                // A catch-all also matches package names.
                if !alias.prefix.isEmpty { return .missing }
            }
            if let base = settings.base, let path = Self.join(base, name), let found = find(path) { return .file(found) }
            if let found = inPackages(name) { return .file(found) }
            return .outside
        }

        private static let extensions = ["ts", "tsx", "d.ts", "js", "jsx", "mjs", "cjs", "mts", "cts", "json"]

        private func find(_ path: String) -> String? {
            if known.contains(path) { return path }
            for ending in Self.extensions where known.contains(path + "." + ending) { return path + "." + ending }
            // TypeScript lets `./a.js` mean `./a.ts`.
            let written = (path as NSString).pathExtension
            let meant = ["js": ["ts", "tsx"], "jsx": ["tsx"], "mjs": ["mts"], "cjs": ["cts"]][written] ?? []
            let stem = (path as NSString).deletingPathExtension
            for ending in meant where known.contains(stem + "." + ending) { return stem + "." + ending }
            let index = path.isEmpty ? "index" : path + "/index"
            for ending in Self.extensions where known.contains(index + "." + ending) { return index + "." + ending }
            return nil
        }

        /// A path relative to the project, or nil if it leads out of it.
        static func join(_ folder: String, _ path: String) -> String? {
            var parts = folder.split(separator: "/").map(String.init)
            for part in path.split(separator: "/") {
                switch part {
                case ".": continue
                case "..":
                    if parts.isEmpty { return nil }
                    parts.removeLast()
                default: parts.append(String(part))
                }
            }
            return parts.joined(separator: "/")
        }

        // MARK: tsconfig.json

        private mutating func settings(for folder: String) -> Settings {
            if let found = settings[folder] { return found }
            var result = Settings()
            if let config = ["tsconfig.json", "jsconfig.json"].lazy
                .map({ folder.isEmpty ? $0 : folder + "/" + $0 }).first(where: known.contains) {
                result = read(config, depth: 0)
            } else if !folder.isEmpty {
                result = settings(for: (folder as NSString).deletingLastPathComponent)
            }
            settings[folder] = result
            return result
        }

        private func read(_ config: String, depth: Int) -> Settings {
            guard depth < 5, let text = try? String(contentsOf: root.appending(path: config), encoding: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: Data(Self.plainJSON(text).utf8)) as? [String: Any]
            else { return Settings() }
            let folder = (config as NSString).deletingLastPathComponent

            var result = Settings()
            let parents = (json["extends"] as? [String]) ?? (json["extends"] as? String).map { [$0] } ?? []
            for parent in parents where parent.hasPrefix(".") {
                guard var path = Self.join(folder, parent) else { continue }
                if !path.hasSuffix(".json") { path += ".json" }
                let inherited = read(path, depth: depth + 1)
                result.base = inherited.base ?? result.base
                if !inherited.aliases.isEmpty { result.aliases = inherited.aliases }
            }

            let options = json["compilerOptions"] as? [String: Any] ?? [:]
            if let base = options["baseUrl"] as? String { result.base = Self.join(folder, base) }
            if let paths = options["paths"] as? [String: [String]] {
                let start = result.base ?? folder
                result.aliases = paths.map { pattern, targets in
                    let pieces = pattern.split(separator: "*", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                    return (pieces[0], pieces.count > 1 ? pieces[1] : "", pieces.count == 1,
                            targets.compactMap { Self.join(start, $0) })
                }
                .sorted { ($0.prefix.count, $0.prefix) > ($1.prefix.count, $1.prefix) }
            }
            return result
        }

        /// JSON with comments and trailing commas, as tsconfig allows, without them.
        static func plainJSON(_ text: String) -> String {
            let input = Array(text.unicodeScalars)
            var output = String.UnicodeScalarView()
            var index = 0, inString = false
            while index < input.count {
                let character = input[index], next = index + 1 < input.count ? input[index + 1] : nil
                if inString {
                    output.append(character)
                    if character == "\\", let next {
                        output.append(next)
                        index += 1
                    } else if character == "\"" {
                        inString = false
                    }
                } else if character == "/", next == "/" {
                    while index < input.count, input[index] != "\n" { index += 1 }
                    continue
                } else if character == "/", next == "*" {
                    index += 2
                    while index + 1 < input.count, !(input[index] == "*" && input[index + 1] == "/") { index += 1 }
                    index += 2
                    continue
                } else {
                    if character == "}" || character == "]",
                       let last = output.lastIndex(where: { !$0.properties.isWhitespace }), output[last] == "," {
                        output.remove(at: last)
                    }
                    if character == "\"" { inString = true }
                    output.append(character)
                }
                index += 1
            }
            return String(output)
        }
    }
}
