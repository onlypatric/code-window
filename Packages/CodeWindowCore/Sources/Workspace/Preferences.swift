import Foundation

/// How a project wants its files edited. Every setting is optional, so layers
/// can be put on top of each other: what you set, then the project's
/// `.codewindow/settings.json`, then `.editorconfig`.
public struct Preferences: Codable, Equatable, Sendable {
    public var tabWidth: Int?
    public var insertSpaces: Bool?
    public var wrap: Bool?
    public var indentGuides: Bool?
    public var stickyScroll: Bool?
    public var blame: Bool?
    public var showHidden: Bool?
    public var trimOnSave: Bool?
    public var finalNewline: Bool?
    public var formatPythonOnSave: Bool?
    public var formatWebOnSave: Bool?
    /// `lf` or `crlf`.
    public var endOfLine: String?
    /// More names the explorer leaves out.
    public var hide: [String]?

    public init() {}

    public func merging(_ other: Preferences) -> Preferences {
        var result = self
        func take<Value>(_ key: WritableKeyPath<Preferences, Value?>) {
            if let value = other[keyPath: key] { result[keyPath: key] = value }
        }
        take(\.tabWidth); take(\.insertSpaces); take(\.wrap); take(\.indentGuides); take(\.stickyScroll); take(\.blame)
        take(\.showHidden); take(\.trimOnSave); take(\.finalNewline); take(\.formatPythonOnSave); take(\.formatWebOnSave)
        take(\.endOfLine); take(\.hide)
        return result
    }

    public static func folder(of project: URL) -> URL { project.appending(path: ".codewindow", directoryHint: .isDirectory) }

    /// Nil without the file. Throws if it's there and can't be read.
    public static func project(at project: URL) throws -> Preferences? {
        let file = folder(of: project).appending(path: "settings.json", directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try JSONDecoder().decode(Preferences.self, from: data)
    }
}

/// The part of `.editorconfig` that says how to write a file.
public enum EditorConfig {
    /// What applies to a file, from the files in its folder and those above,
    /// stopping at `root = true`. Nearer files win.
    public static func preferences(for file: URL, upTo project: URL) -> Preferences {
        var layers: [Preferences] = []
        var folder = file.deletingLastPathComponent()
        while true {
            if let text = try? String(contentsOf: folder.appending(path: ".editorconfig", directoryHint: .notDirectory), encoding: .utf8) {
                let name = String(file.path(percentEncoded: false).dropFirst(folder.path(percentEncoded: false).count).drop { $0 == "/" })
                let (values, isRoot) = read(text, for: name)
                layers.append(values)
                if isRoot { break }
            }
            if folder.standardizedFileURL.path() == project.standardizedFileURL.path() || folder.pathComponents.count <= project.pathComponents.count { break }
            folder = folder.deletingLastPathComponent()
        }
        return layers.reversed().reduce(Preferences()) { $0.merging($1) }
    }

    /// `path` is relative to the folder the file is in.
    static func read(_ text: String, for path: String) -> (Preferences, isRoot: Bool) {
        var values: [String: String] = [:]
        var isRoot = false, applies = true, inSection = false
        for line in text.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") || line.hasPrefix(";") { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                inSection = true
                applies = matches(String(line.dropFirst().dropLast()), path)
                continue
            }
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            guard parts.count == 2 else { continue }
            if !inSection { isRoot = isRoot || parts == ["root", "true"] } else if applies { values[parts[0]] = parts[1] }
        }
        var result = Preferences()
        result.insertSpaces = values["indent_style"].map { $0 == "space" }
        result.tabWidth = (values["indent_size"].flatMap { Int($0) } ?? values["tab_width"].flatMap { Int($0) }).flatMap { (1...16).contains($0) ? $0 : nil }
        result.trimOnSave = values["trim_trailing_whitespace"].map { $0 == "true" }
        result.finalNewline = values["insert_final_newline"].map { $0 == "true" }
        result.endOfLine = values["end_of_line"].flatMap { ["lf", "crlf"].contains($0) ? $0 : nil }
        return (result, isRoot)
    }

    /// `*`, `**`, `?`, `[…]` and `{a,b}`. A pattern without a slash matches the
    /// file's name in any folder.
    static func matches(_ pattern: String, _ path: String) -> Bool {
        var expression = "", braces = 0, inSet = false
        var characters = Substring(pattern.hasPrefix("/") ? String(pattern.dropFirst()) : pattern)
        while let character = characters.popFirst() {
            switch character {
            case "*":
                if characters.first == "*" { characters.removeFirst(); expression += ".*" } else { expression += "[^/]*" }
            case "?": expression += "[^/]"
            case "{": braces += 1; expression += "(?:"
            case "}" where braces > 0: braces -= 1; expression += ")"
            case "," where braces > 0: expression += "|"
            case "[": inSet = true; expression += "["; if characters.first == "!" { characters.removeFirst(); expression += "^" }
            case "]" where inSet: inSet = false; expression += "]"
            default: expression += NSRegularExpression.escapedPattern(for: String(character))
            }
        }
        let prefix = pattern.contains("/") ? "^" : "^(?:.*/)?"
        return path.range(of: prefix + expression + "$", options: .regularExpression) != nil
    }
}

/// A piece of code to drop in by typing its prefix and pressing Tab, in the
/// format VS Code uses.
public struct CodeSnippet: Equatable, Sendable {
    public var name: String
    public var prefix: String
    public var body: String
    /// Empty means every language.
    public var scopes: Set<String>

    private struct Written: Decodable {
        var prefix: String
        var body: Lines
        var scope: String?
    }

    /// One string, or a list of lines.
    private struct Lines: Decodable {
        var text: String
        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let lines = try? container.decode([String].self) { text = lines.joined(separator: "\n") } else { text = try container.decode(String.self) }
        }
    }

    public static func parse(_ data: Data) throws -> [CodeSnippet] {
        try JSONDecoder().decode([String: Written].self, from: data).map { name, written in
            CodeSnippet(name: name, prefix: written.prefix, body: written.body.text,
                        scopes: Set((written.scope ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }))
        }.sorted { $0.prefix < $1.prefix }
    }
}
