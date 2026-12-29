import Foundation
import SwiftTreeSitter
import TreeSitterTSX
import TreeSitterTypeScript

/// Finds what a JavaScript or TypeScript file imports.
public enum ImportScanner {
    public struct Statement: Sendable, Equatable {
        public let specifier: String
        /// `import type`, which is gone once the code runs.
        public let isTypeOnly: Bool
        /// Counted from 0.
        public let line: Int
    }

    private struct Grammar: @unchecked Sendable {
        let language: Language
        /// A compiled query is only read, so threads can share it.
        let query: Query?

        init(_ pointer: OpaquePointer) {
            language = Language(pointer)
            let source = """
                (import_statement source: (string) @source)
                (export_statement source: (string) @source)
                (call_expression function: (import) arguments: (arguments . (string) @source))
                (call_expression function: (identifier) @function arguments: (arguments . (string) @source))
                (import_require_clause source: (string) @source)
                """
            query = try? Query(language: language, data: Data(source.utf8))
        }
    }

    private static let typescript = Grammar(tree_sitter_typescript())
    // Also right for JavaScript, with or without JSX.
    private static let tsx = Grammar(tree_sitter_tsx())

    public static func imports(in text: String, fileName: String) -> [Statement] {
        let grammar = ["ts", "mts", "cts"].contains((fileName as NSString).pathExtension.lowercased()) ? typescript : tsx
        let parser = Parser()
        guard let query = grammar.query, (try? parser.setLanguage(grammar.language)) != nil,
              let tree = parser.parse(text)
        else { return [] }

        let string = text as NSString
        var found: [Statement] = []
        var line = 0, counted = 0
        var matches: [(source: NSRange, start: Int)] = []
        let cursor = query.execute(in: tree)
        while let match = cursor.next() {
            var source: NSRange?, function: NSRange?, parent: Node?
            for capture in match.captures {
                if capture.name == "function" {
                    function = capture.node.range
                } else {
                    source = capture.node.range
                    parent = capture.node.parent
                }
            }
            if let function, string.substring(with: function) != "require" { continue }
            guard let source, source.length > 2 else { continue }
            matches.append((source, parent?.range.location ?? source.location))
        }
        for (source, start) in matches.sorted(by: { $0.source.location < $1.source.location }) {
            while counted < source.location {
                if string.character(at: counted) == 10 { line += 1 }
                counted += 1
            }
            let before = string.substring(with: NSRange(location: start, length: max(0, source.location - start)))
            let words = before.split(whereSeparator: \.isWhitespace).prefix(2)
            let isTypeOnly = words.count == 2 && ["import", "export"].contains(words.first) && words.last == "type"
            found.append(Statement(
                specifier: string.substring(with: NSRange(location: source.location + 1, length: source.length - 2)),
                isTypeOnly: isTypeOnly, line: line))
        }
        return found
    }
}
