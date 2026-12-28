import Foundation

/// A change made by a typing command, and what to select afterwards.
public struct TypingChange: Equatable, Sendable {
    public var edit: TextEdit
    public var selection: NSRange
}

/// What Return, Tab, brackets and Toggle Comment do. Each function looks at
/// the text and returns the change to make, or nil for the normal behavior.
public struct EditingRules: Sendable {
    public var language: SourceLanguage?
    /// One level of indentation: a tab, or some spaces.
    public var indentUnit: String
    public var lineEnding: String

    public init(language: SourceLanguage?, indentUnit: String, lineEnding: String) {
        self.language = language
        self.indentUnit = indentUnit
        self.lineEnding = lineEnding
    }

    /// Works out the indentation and line endings a file already uses.
    public init(language: SourceLanguage?, text: String) {
        self.language = language
        lineEnding = text.prefix(20_000).contains("\r\n") ? "\r\n" : "\n"

        var tabs = 0, spaces: [Int: Int] = [:], previous = 0
        for line in text.prefix(20_000).split(whereSeparator: \.isNewline) {
            if line.first == "\t" { tabs += 1; previous = 0; continue }
            let width = line.prefix { $0 == " " }.count
            if width == line.count { continue }
            // The steps between lines show the unit, not the widths themselves.
            if width > previous, [2, 4, 8].contains(width - previous) { spaces[width - previous, default: 0] += 1 }
            previous = width
        }
        let common = spaces.max { ($0.value, -$0.key) < ($1.value, -$1.key) }
        if tabs > (common?.value ?? 0) {
            indentUnit = "\t"
        } else {
            indentUnit = String(repeating: " ", count: common?.key ?? (language == .python || language == nil ? 4 : 2))
        }
    }

    // MARK: Return

    /// Starts a new line at the same indentation, one level deeper after an
    /// opening bracket or a Python colon.
    public func newline(in text: NSString, selection: NSRange) -> TypingChange {
        let lineStart = text.lineRange(for: NSRange(location: selection.location, length: 0)).location
        let before = text.substring(with: NSRange(location: lineStart, length: selection.location - lineStart))
        let indent = String(before.prefix { $0 == " " || $0 == "\t" })
        let trimmed = before.trimmingCharacters(in: .whitespaces)

        let closer = trimmed.last.flatMap { Self.pairs[$0] }.flatMap { ")]}".contains($0) ? $0 : nil }
        let opensBlock = language == .python && trimmed.hasSuffix(":") && !trimmed.hasPrefix("#")
        var inserted = lineEnding + indent
        if closer != nil || opensBlock { inserted += indentUnit }
        let cursor = selection.location + inserted.utf16.count

        // Between brackets, the closing one gets its own line.
        if let closer, character(in: text, at: NSMaxRange(selection)) == closer {
            inserted += lineEnding + indent
        }
        return TypingChange(
            edit: TextEdit(range: selection, replacement: inserted), selection: NSRange(location: cursor, length: 0))
    }

    // MARK: Brackets and quotes

    static let pairs: [Character: Character] = [
        "(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'", "`": "`",
    ]

    /// Adds the closing half of a pair, wraps the selection in it, or steps
    /// over a closing half that's already there.
    public func typing(_ typed: String, in text: NSString, selection: NSRange) -> TypingChange? {
        guard language != nil, typed.count == 1, let character = typed.first else { return nil }
        let next = self.character(in: text, at: NSMaxRange(selection))
        let isClosing = Self.pairs.values.contains(character)

        if selection.length == 0, isClosing, next == character {
            return TypingChange(
                edit: TextEdit(range: selection, replacement: ""),
                selection: NSRange(location: selection.location + 1, length: 0))
        }
        guard let closing = Self.pairs[character] else { return nil }
        // An apostrophe in prose isn't a quote.
        if language == .markdown, closing == character, character != "`" { return nil }

        if selection.length > 0 {
            let wrapped = typed + text.substring(with: selection) + String(closing)
            return TypingChange(
                edit: TextEdit(range: selection, replacement: wrapped),
                selection: NSRange(location: selection.location + 1, length: selection.length))
        }
        if let next, !next.isWhitespace, !")]}>,;:".contains(next) { return nil }
        if closing == character, let previous = self.character(in: text, at: selection.location - 1),
           previous.isLetter || previous.isNumber || previous == character { return nil }
        return TypingChange(
            edit: TextEdit(range: selection, replacement: typed + String(closing)),
            selection: NSRange(location: selection.location + 1, length: 0))
    }

    /// Deletes both halves of an empty pair.
    public func deleteBackward(in text: NSString, selection: NSRange) -> TypingChange? {
        guard language != nil, selection.length == 0,
              let previous = character(in: text, at: selection.location - 1),
              let closing = Self.pairs[previous], character(in: text, at: selection.location) == closing
        else { return nil }
        let start = selection.location - 1
        return TypingChange(
            edit: TextEdit(range: NSRange(location: start, length: 2), replacement: ""),
            selection: NSRange(location: start, length: 0))
    }

    // MARK: Indentation

    /// Tab: moves to the next stop, or indents every selected line.
    public func indent(in text: NSString, selection: NSRange) -> TypingChange {
        if selection.length > 0, text.substring(with: selection).contains(where: \.isNewline) {
            return changeLines(in: text, selection: selection) { lines in
                lines.map { $0.allSatisfy(\.isWhitespace) ? $0 : indentUnit + $0 }
            }
        }
        var inserted = indentUnit
        if indentUnit != "\t" {
            let lineStart = text.lineRange(for: NSRange(location: selection.location, length: 0)).location
            inserted = String(repeating: " ", count: indentUnit.count - (selection.location - lineStart) % indentUnit.count)
        }
        return TypingChange(
            edit: TextEdit(range: selection, replacement: inserted),
            selection: NSRange(location: selection.location + inserted.utf16.count, length: 0))
    }

    /// Shift-Tab: takes one level off every selected line.
    public func outdent(in text: NSString, selection: NSRange) -> TypingChange {
        changeLines(in: text, selection: selection) { lines in
            lines.map { line in
                if line.hasPrefix("\t") { return String(line.dropFirst()) }
                let spaces = line.prefix { $0 == " " }.count
                return String(line.dropFirst(min(spaces, indentUnit == "\t" ? 4 : indentUnit.count)))
            }
        }
    }

    // MARK: Comments

    /// Comments out the selected lines, or restores them if they all are.
    public func toggleComment(in text: NSString, selection: NSRange) -> TypingChange? {
        guard let (start, end) = language?.commentMarkers else { return nil }
        return changeLines(in: text, selection: selection) { lines in
            let used = lines.filter { !$0.allSatisfy(\.isWhitespace) }
            guard !used.isEmpty else { return lines }
            let isCommented = used.allSatisfy { line in
                let code = line.trimmingCharacters(in: .whitespaces)
                return code.hasPrefix(start) && code.hasSuffix(end)
                    && code.utf8.count >= start.utf8.count + end.utf8.count
            }
            // All markers line up at the shallowest line.
            let depth = used.map { $0.prefix { $0 == " " || $0 == "\t" }.count }.min() ?? 0

            return lines.map { line in
                if line.allSatisfy(\.isWhitespace) { return line }
                if !isCommented {
                    return line.prefix(depth) + start + " " + line.dropFirst(depth) + (end.isEmpty ? "" : " " + end)
                }
                let indent = line.prefix { $0 == " " || $0 == "\t" }
                var code = line.dropFirst(indent.count + start.count)
                if code.first == " " { code = code.dropFirst() }
                if !end.isEmpty {
                    while code.last?.isWhitespace == true { code = code.dropLast() }
                    code = code.dropLast(end.count)
                    if code.last == " " { code = code.dropLast() }
                }
                return String(indent + code)
            }
        }
    }

    // MARK: Helpers

    private func character(in text: NSString, at location: Int) -> Character? {
        guard location >= 0, location < text.length,
              let scalar = Unicode.Scalar(text.character(at: location)) else { return nil }
        return Character(scalar)
    }

    /// Replaces the selected lines, keeping their line endings and a sensible
    /// selection. A selection that ends at the start of a line leaves it out.
    private func changeLines(
        in text: NSString, selection: NSRange, _ change: ([String]) -> [String]
    ) -> TypingChange {
        var covered = selection
        if covered.length > 0, text.character(at: NSMaxRange(covered) - 1) == 10 { covered.length -= 1 }
        var range = text.lineRange(for: covered)
        // Leave the last line ending alone.
        while range.length > 0, [10, 13].contains(text.character(at: NSMaxRange(range) - 1)) { range.length -= 1 }

        let old = text.substring(with: range).components(separatedBy: lineEnding)
        let new = change(old)
        let replacement = new.joined(separator: lineEnding)

        let result: NSRange
        if selection.length == 0 {
            // Keep the cursor beside the same character.
            let delta = replacement.utf16.count - range.length
            result = NSRange(location: max(range.location, selection.location + delta), length: 0)
        } else {
            result = NSRange(location: range.location, length: replacement.utf16.count)
        }
        return TypingChange(edit: TextEdit(range: range, replacement: replacement), selection: result)
    }
}
