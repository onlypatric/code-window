import Foundation
import SwiftTreeSitter
import TreeSitterBash
import TreeSitterCSS
import TreeSitterHTML
import TreeSitterJSON
import TreeSitterJavaScript
import TreeSitterMarkdown
import TreeSitterMarkdownInline
import TreeSitterPython
import TreeSitterTSX
import TreeSitterTypeScript

/// Loads each grammar and its queries once, the first time it's needed.
enum Grammar {
    /// Finds a grammar by language name, file extension, or the names that
    /// Markdown and HTML use for code inside them.
    static func configuration(named name: String) -> LanguageConfiguration? {
        if name == "markdown_inline" { return markdownInline }
        return switch SourceLanguage(injectedName: name) {
        case .javascript: javascript
        case .typescript: typescript
        case .tsx: tsx
        case .html: html
        case .css: css
        case .json: json
        case .python: python
        case .shell: shell
        case .markdown: markdown
        case .modelfile, nil: nil
        }
    }

    private static let javascript = load(
        tree_sitter_javascript(), name: "javascript", highlights: ["ecma", "jsx"])
    private static let typescript = load(
        tree_sitter_typescript(), name: "typescript", highlights: ["ecma", "typescript"])
    private static let tsx = load(
        tree_sitter_tsx(), name: "tsx", highlights: ["ecma", "typescript", "jsx"])
    private static let html = load(tree_sitter_html(), name: "html", highlights: ["html"], injections: "html")
    private static let css = load(tree_sitter_css(), name: "css", highlights: ["css"])
    private static let json = load(tree_sitter_json(), name: "json", highlights: ["json"])
    private static let python = load(tree_sitter_python(), name: "python", highlights: ["python"])
    private static let shell = load(tree_sitter_bash(), name: "shell", highlights: ["bash"])
    private static let markdown = load(
        tree_sitter_markdown(), name: "markdown", highlights: ["markdown"], injections: "markdown")
    private static let markdownInline = load(
        tree_sitter_markdown_inline(), name: "markdown_inline", highlights: ["markdown_inline"])

    private static func load(
        _ pointer: OpaquePointer, name: String, highlights: [String], injections: String? = nil
    ) -> LanguageConfiguration? {
        let language = Language(pointer)
        do {
            var queries: [Query.Definition: Query] = [
                .highlights: try Query(language: language, data: queryText(highlights.map { $0 + "-highlights" })),
            ]
            if let injections {
                queries[.injections] = try Query(language: language, data: queryText([injections + "-injections"]))
            }
            return LanguageConfiguration(language, name: name, queries: queries)
        } catch {
            assertionFailure("The \(name) grammar and its queries don't match: \(error)")
            return nil
        }
    }

    private static func queryText(_ names: [String]) throws -> Data {
        var data = Data()
        for name in names {
            guard let url = Bundle.module.url(forResource: name, withExtension: "scm", subdirectory: "Queries")
            else { throw CocoaError(.fileNoSuchFile) }
            data += try Data(contentsOf: url) + Data("\n".utf8)
        }
        return data
    }
}
