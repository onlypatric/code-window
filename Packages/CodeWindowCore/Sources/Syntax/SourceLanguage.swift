import Foundation

/// The languages with highlighting. Everything else is plain text.
public enum SourceLanguage: String, CaseIterable, Sendable {
    case javascript, typescript, tsx, html, css, json, python, shell, markdown, modelfile

    /// Decides from the file name, then from a `#!` line.
    public init?(fileName: String, firstLine: String = "") {
        let name = fileName.lowercased()
        let fileExtension = (name as NSString).pathExtension
        if let language = Self.byExtension[fileExtension] ?? Self.byName[name] {
            self = language
        } else if let language = Self.language(ofShebang: firstLine) {
            self = language
        } else {
            return nil
        }
    }

    /// Also reads the text, for a file whose name says too little.
    public init?(fileName: String, text: String) {
        let firstLine = String(text.prefix { !$0.isNewline }.prefix(200))
        if let language = Self(fileName: fileName, firstLine: firstLine) {
            self = language
        } else if (fileName as NSString).pathExtension.lowercased() == "template", Modelfile.looksLike(text) {
            self = .modelfile
        } else {
            return nil
        }
    }

    /// The language named in a Markdown code block or an HTML element.
    init?(injectedName: String) {
        let name = injectedName.lowercased()
        guard let language = Self(rawValue: name) ?? Self.byExtension[name] else { return nil }
        self = language
    }

    private static let byExtension: [String: SourceLanguage] = [
        "js": .javascript, "mjs": .javascript, "cjs": .javascript, "jsx": .javascript,
        "ts": .typescript, "mts": .typescript, "cts": .typescript, "tsx": .tsx,
        "html": .html, "htm": .html, "css": .css,
        "json": .json, "jsonc": .json, "webmanifest": .json,
        "py": .python, "pyi": .python, "pyw": .python,
        "sh": .shell, "bash": .shell, "zsh": .shell, "command": .shell,
        "md": .markdown, "markdown": .markdown,
        "modelfile": .modelfile,
    ]

    private static let byName: [String: SourceLanguage] = [
        ".zshrc": .shell, ".zshenv": .shell, ".zprofile": .shell, ".zlogin": .shell, ".zlogout": .shell,
        ".bashrc": .shell, ".bash_profile": .shell, ".profile": .shell, ".envrc": .shell,
        "modelfile": .modelfile,
        ".prettierrc": .json, ".eslintrc": .json, ".babelrc": .json,
    ]

    private static func language(ofShebang line: String) -> SourceLanguage? {
        guard line.hasPrefix("#!") else { return nil }
        // "#!/usr/bin/env -S python3 -u" and "#!/bin/zsh" both name a program.
        let words = line.dropFirst(2).split(whereSeparator: \.isWhitespace)
            .map { ($0 as NSString).lastPathComponent }
        guard let program = words.first(where: { $0 != "env" && !$0.hasPrefix("-") }) else { return nil }
        if ["sh", "bash", "zsh", "dash", "ksh"].contains(program) { return .shell }
        if program.hasPrefix("python") { return .python }
        if ["node", "bun"].contains(program) { return .javascript }
        if ["deno", "tsx", "ts-node"].contains(program) { return .typescript }
        return nil
    }

    public var displayName: String {
        switch self {
        case .javascript: "JavaScript"
        case .typescript: "TypeScript"
        case .tsx: "TypeScript React"
        case .html: "HTML"
        case .css: "CSS"
        case .json: "JSON"
        case .python: "Python"
        case .shell: "Shell"
        case .markdown: "Markdown"
        case .modelfile: "Modelfile"
        }
    }

    /// What goes around commented-out code. The end is empty for languages
    /// that comment to the end of the line.
    public var commentMarkers: (start: String, end: String) {
        switch self {
        case .javascript, .typescript, .tsx, .json: ("//", "")
        case .python, .shell, .modelfile: ("#", "")
        case .css: ("/*", "*/")
        case .html, .markdown: ("<!--", "-->")
        }
    }
}
