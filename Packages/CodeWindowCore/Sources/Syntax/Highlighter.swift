import Foundation
import SwiftTreeSitter

/// What a piece of code is, for choosing its color.
public enum TokenKind: UInt8, Sendable, CaseIterable {
    case plain, comment, string, number, constant, keyword, function, type, tag, attribute, property, heading, link

    /// Maps a query's capture, such as `string.special.key`. Nil means the
    /// capture says nothing about color.
    init?(capture: [String]) {
        guard let first = capture.first else { return nil }
        switch first {
        case "comment": self = .comment
        case "string": self = capture.last == "key" ? .property : .string
        case "escape", "number": self = .number
        case "constant": self = .constant
        case "keyword", "import", "media", "charset", "keyframes", "supports", "namespace": self = .keyword
        case "function": self = .function
        case "type", "constructor": self = .type
        case "tag": self = .tag
        case "attribute": self = .attribute
        case "property": self = .property
        case "variable": self = capture.last == "builtin" ? .keyword : .plain
        // These sit inside colored text, such as `${name}` in a string.
        case "embedded", "operator", "punctuation": self = .plain
        case "text":
            switch capture.last {
            case "title", "strong", "emphasis": self = .heading
            case "uri", "reference": self = .link
            case "literal": self = .string
            default: return nil
            }
        default: return nil
        }
    }
}

/// A stretch of text with one color. Tokens never overlap.
public struct Token: Sendable, Equatable {
    public let range: NSRange
    public let kind: TokenKind
}

/// Parses one document and finds its tokens, away from the main actor.
///
/// It keeps its own copy of the text, because the parser reads it while the
/// person may already be typing the next character. Send it every edit, in order.
public actor Highlighter {
    /// Nil for a Modelfile, which has a reader of its own.
    private let grammar: LanguageConfiguration?
    private let parser = Parser()
    private let text: NSMutableString
    private var tree: MutableTree?
    private var lines: LineIndex

    /// Parses the whole text, which can take most of a second for 5 MB.
    /// Returns nil if the grammar can't be loaded.
    public init?(language: SourceLanguage, text: String) async {
        if language == .modelfile {
            grammar = nil
        } else {
            guard let grammar = Grammar.configuration(named: language.rawValue),
                  (try? parser.setLanguage(grammar.language)) != nil
            else { return nil }
            self.grammar = grammar
        }
        self.text = NSMutableString(string: text)
        self.lines = LineIndex(text)
        if grammar != nil { tree = Self.parse(self.text, with: parser, reusing: nil) }
    }

    public func apply(_ edits: [TextEdit]) {
        guard !edits.isEmpty else { return }
        for edit in edits {
            let end = NSMaxRange(edit.range), newEnd = edit.range.location + edit.replacement.utf16.count
            let start = point(at: edit.range.location), oldEnd = point(at: end)
            text.replaceCharacters(in: edit.range, with: edit.replacement)
            lines.apply(edit)
            tree?.edit(InputEdit(
                startByte: edit.range.location * 2, oldEndByte: end * 2, newEndByte: newEnd * 2,
                startPoint: start, oldEndPoint: oldEnd, newEndPoint: point(at: newEnd)))
        }
        // Only the parts touched by the edits are parsed again.
        if grammar != nil { tree = Self.parse(text, with: parser, reusing: tree) }
    }

    /// The tokens in a range, in order. Plain text is left out.
    public func tokens(in range: NSRange) -> [Token] {
        let range = NSIntersectionRange(range, NSRange(location: 0, length: text.length))
        guard range.length > 0 else { return [] }
        guard let grammar else {
            // Small files, and a value can begin anywhere above, so it reads all.
            return Modelfile.scan(text as String).tokens.compactMap { token in
                let part = NSIntersectionRange(token.range, range)
                return part.length > 0 ? Token(range: part, kind: token.kind) : nil
            }
        }
        guard let tree else { return [] }

        var kinds = [TokenKind](repeating: .plain, count: range.length)
        paint(tree, grammar: grammar, source: text, offset: 0, depth: 0, range: range, into: &kinds)

        var tokens: [Token] = []
        var start = 0
        for index in 1...kinds.count where index == kinds.count || kinds[index] != kinds[start] {
            if kinds[start] != .plain {
                tokens.append(Token(
                    range: NSRange(location: range.location + start, length: index - start), kind: kinds[start]))
            }
            start = index
        }
        return tokens
    }

    // MARK: Painting

    /// Fills in the kind of every character of `range`, first from this tree
    /// and then from the code embedded in it.
    ///
    /// Embedded code is parsed again each time, and only where it's visible.
    /// It's usually short, and there's no state that could go stale.
    ///
    /// - Parameters:
    ///   - source: The text the tree was made from.
    ///   - offset: Where `source` starts in the document.
    ///   - range: The part of the document that `kinds` covers.
    private func paint(
        _ tree: MutableTree, grammar: LanguageConfiguration, source: NSString, offset: Int, depth: Int,
        range: NSRange, into kinds: inout [TokenKind]
    ) {
        let visible = NSIntersectionRange(range, NSRange(location: offset, length: source.length))
        guard visible.length > 0, let highlights = grammar.queries[.highlights] else { return }
        let local = NSRange(location: visible.location - offset, length: visible.length)
        let context = Predicate.Context(textProvider: { range, _ in
            NSMaxRange(range) <= source.length ? source.substring(with: range) : nil
        })

        struct Capture {
            let range: NSRange
            let kind: TokenKind
            let order: (location: Int, shorter: Int, detail: Int, pattern: Int)
        }
        let cursor = highlights.execute(in: tree)
        cursor.setRange(local)
        let captures = cursor.resolve(with: context).flatMap(\.captures)
            .compactMap { capture -> Capture? in
                guard let kind = TokenKind(capture: capture.nameComponents) else { return nil }
                let range = capture.range
                return Capture(range: range, kind: kind, order: (
                    range.location, -range.length, capture.nameComponents.count, capture.patternIndex))
            }
            // Outer pieces first, so inner and more specific ones win.
            .sorted { $0.order < $1.order }
        for capture in captures {
            let piece = NSIntersectionRange(capture.range, local)
            let start = piece.location + offset - range.location
            for index in 0..<piece.length { kinds[start + index] = capture.kind }
        }

        guard depth < 3, let injections = grammar.queries[.injections] else { return }
        let injectionCursor = injections.execute(in: tree)
        injectionCursor.setRange(local)
        for injection in injectionCursor.resolve(with: context).injections() {
            guard let grammar = Grammar.configuration(named: injection.name) else { continue }
            let parser = Parser()
            guard (try? parser.setLanguage(grammar.language)) != nil else { continue }
            let embedded = source.substring(with: injection.range) as NSString
            guard let tree = Self.parse(embedded, with: parser, reusing: nil) else { continue }
            paint(tree, grammar: grammar, source: embedded, offset: offset + injection.range.location,
                  depth: depth + 1, range: range, into: &kinds)
        }
    }

    // MARK: Parsing

    /// Hands the parser the text in pieces, instead of all of it at once.
    private static func parse(_ text: NSString, with parser: Parser, reusing tree: MutableTree?) -> MutableTree? {
        parser.parse(tree: tree, readBlock: { byteOffset, _ in
            let location = byteOffset / 2
            let length = min(8192, text.length - location)
            guard length > 0 else { return nil }
            var data = Data(count: length * 2)
            data.withUnsafeMutableBytes { buffer in
                guard let units = buffer.bindMemory(to: unichar.self).baseAddress else { return }
                text.getCharacters(units, range: NSRange(location: location, length: length))
            }
            return data
        })
    }

    /// The row and column, in bytes. Python and Markdown need real columns.
    private func point(at location: Int) -> Point {
        let line = lines.line(at: location)
        return Point(row: line, column: (location - lines.start(ofLine: line)) * 2)
    }
}
