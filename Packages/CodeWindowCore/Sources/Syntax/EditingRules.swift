import Foundation

/// A change made by a typing command, and what to select afterwards.
public struct TypingChange: Equatable, Sendable {
    public var edit: TextEdit
    public var selection: NSRange

    public init(edit: TextEdit, selection: NSRange) {
        self.edit = edit
        self.selection = selection
    }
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
        if character == ">" { return closingTag(in: text, selection: selection) }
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

    /// Elements that never have a closing tag.
    private static let voidElements: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr",
    ]

    /// Typing the `>` of an opening tag adds the closing one after the cursor,
    /// in HTML and JSX.
    private func closingTag(in text: NSString, selection: NSRange) -> TypingChange? {
        guard let language, [.html, .javascript, .tsx].contains(language), selection.length == 0 else { return nil }
        let start = text.lineRange(for: NSRange(location: selection.location, length: 0)).location
        let before = text.substring(with: NSRange(location: start, length: selection.location - start))
        // A name right after `<`, then attributes, whose values may hold anything.
        let pattern = #"<([A-Za-z][\w.:-]*)(\s(?:"[^"]*"|'[^']*'|\{[^{}]*\}|[^<>"'{}])*)?$"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: before, range: NSRange(location: 0, length: before.utf16.count))
        else { return nil }
        let line = before as NSString
        let name = line.substring(with: match.range(at: 1))
        guard !line.hasSuffix("/"), !Self.voidElements.contains(name.lowercased()) else { return nil }
        // In code, `Array<string>` is a type and not a tag.
        if language != .html, match.range.location > 0,
           let previous = character(in: line, at: match.range.location - 1),
           previous.isLetter || previous.isNumber || previous == "_" || previous == "$" { return nil }
        return TypingChange(
            edit: TextEdit(range: selection, replacement: "></\(name)>"),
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

    // MARK: Lines

    /// The whole lines the selection touches, with the last line ending. A
    /// selection that ends at the start of a line leaves that line out.
    private func lines(of selection: NSRange, in text: NSString) -> NSRange {
        var covered = selection
        if covered.length > 0, text.character(at: NSMaxRange(covered) - 1) == 10 { covered.length -= 1 }
        return text.lineRange(for: covered)
    }

    /// How long the line ending at the end of some text is.
    private func endingLength(of text: NSString) -> Int {
        guard text.length > 0, text.character(at: text.length - 1) == 10 else { return 0 }
        return text.length > 1 && text.character(at: text.length - 2) == 13 ? 2 : 1
    }

    private func withoutEnding(_ text: NSString) -> String {
        text.substring(to: text.length - endingLength(of: text))
    }

    /// Swaps the selected lines with the one above or below. Returns nil at
    /// the top or bottom of the file.
    public func moveLines(in text: NSString, selection: NSRange, down: Bool) -> TypingChange? {
        let block = lines(of: selection, in: text)
        let blockText = text.substring(with: block) as NSString
        if down {
            guard endingLength(of: blockText) > 0, NSMaxRange(block) < text.length else { return nil }
            let next = text.lineRange(for: NSRange(location: NSMaxRange(block), length: 0))
            let nextText = text.substring(with: next) as NSString
            // The last line of a file has no ending, so the two trade theirs.
            let above = withoutEnding(nextText) + lineEnding
            let below = endingLength(of: nextText) > 0 ? blockText as String : withoutEnding(blockText)
            return TypingChange(
                edit: TextEdit(range: NSUnionRange(block, next), replacement: above + below),
                selection: NSRange(location: selection.location + above.utf16.count, length: selection.length))
        }
        guard block.location > 0 else { return nil }
        let previous = text.lineRange(for: NSRange(location: block.location - 1, length: 0))
        let previousText = text.substring(with: previous) as NSString
        let hasEnding = endingLength(of: blockText) > 0
        let replacement = withoutEnding(blockText) + lineEnding
            + (hasEnding ? previousText as String : withoutEnding(previousText))
        // A selection that took in the last line's missing ending gets shorter.
        let location = selection.location - previous.length
        let length = min(selection.length, text.length - selection.location)
        return TypingChange(
            edit: TextEdit(range: NSUnionRange(previous, block), replacement: replacement),
            selection: NSRange(location: location, length: length))
    }

    /// Copies the selected lines below themselves, and selects the upper or
    /// lower copy.
    public func duplicateLines(in text: NSString, selection: NSRange, down: Bool) -> TypingChange {
        let block = lines(of: selection, in: text)
        var copy = text.substring(with: block)
        var inserted = copy
        if endingLength(of: copy as NSString) == 0 {
            inserted = lineEnding + copy
            copy += lineEnding
        }
        let location = down ? selection.location + copy.utf16.count : selection.location
        return TypingChange(
            edit: TextEdit(range: NSRange(location: NSMaxRange(block), length: 0), replacement: inserted),
            selection: NSRange(location: location, length: selection.length))
    }

    /// Removes the selected lines, keeping the cursor in its column.
    public func deleteLines(in text: NSString, selection: NSRange) -> TypingChange {
        var block = lines(of: selection, in: text)
        let column = selection.location - block.location
        var cursor = block.location
        var room = 0
        if NSMaxRange(block) < text.length {
            let next = text.lineRange(for: NSRange(location: NSMaxRange(block), length: 0))
            room = next.length - endingLength(of: text.substring(with: next) as NSString)
        } else if block.location > 0, endingLength(of: text.substring(with: block) as NSString) == 0 {
            // The last line goes together with the ending before it.
            let previous = text.lineRange(for: NSRange(location: block.location - 1, length: 0))
            let ending = endingLength(of: text.substring(with: previous) as NSString)
            block = NSRange(location: block.location - ending, length: block.length + ending)
            cursor = previous.location
            room = previous.length - ending
        }
        return TypingChange(
            edit: TextEdit(range: block, replacement: ""),
            selection: NSRange(location: cursor + min(column, room), length: 0))
    }

    /// Starts an empty line above or below, wherever the cursor is in the line.
    public func insertLine(in text: NSString, selection: NSRange, above: Bool) -> TypingChange {
        let block = lines(of: selection, in: text)
        let line = text.substring(with: block) as NSString
        if above {
            let first = text.substring(with: text.lineRange(for: NSRange(location: block.location, length: 0)))
            let indent = String(first.prefix { $0 == " " || $0 == "\t" })
            return TypingChange(
                edit: TextEdit(range: NSRange(location: block.location, length: 0), replacement: indent + lineEnding),
                selection: NSRange(location: block.location + indent.utf16.count, length: 0))
        }
        let end = NSMaxRange(block) - endingLength(of: line)
        // As Return would at the end of the line, but never splitting a pair.
        var change = newline(in: text, selection: NSRange(location: end, length: 0))
        let parts = change.edit.replacement
        change.edit.replacement = (parts as NSString).substring(to: change.selection.location - end)
        return change
    }

    /// Puts the selected lines on one line, or the next line on this one.
    public func joinLines(in text: NSString, selection: NSRange) -> TypingChange? {
        var block = lines(of: selection, in: text)
        var content = withoutEnding(text.substring(with: block) as NSString)
        if !content.contains(where: \.isNewline) {
            guard endingLength(of: text.substring(with: block) as NSString) > 0, NSMaxRange(block) < text.length else { return nil }
            block = NSUnionRange(block, text.lineRange(for: NSRange(location: NSMaxRange(block), length: 0)))
            content = withoutEnding(text.substring(with: block) as NSString)
        }
        let parts = content.split(whereSeparator: \.isNewline).map(String.init)
        var joined = parts.first ?? ""
        var cursor = joined.utf16.count
        for part in parts.dropFirst() {
            let trimmed = part.drop { $0 == " " || $0 == "\t" }
            while joined.last == " " || joined.last == "\t" { joined.removeLast() }
            cursor = joined.utf16.count
            if !joined.isEmpty, !trimmed.isEmpty { joined += " " }
            joined += trimmed
        }
        return TypingChange(
            edit: TextEdit(range: NSRange(location: block.location, length: content.utf16.count), replacement: joined),
            selection: NSRange(location: block.location + cursor, length: 0))
    }

    /// Indents every selected line, even when only the cursor is in one.
    public func indentLines(in text: NSString, selection: NSRange) -> TypingChange {
        changeLines(in: text, selection: selection) { lines in
            lines.map { $0.allSatisfy(\.isWhitespace) && lines.count > 1 ? $0 : indentUnit + $0 }
        }
    }

    /// Where Home goes: to the first character that isn't a space, or from
    /// there to the very start of the line.
    public func home(in text: NSString, from location: Int) -> Int {
        let start = text.lineRange(for: NSRange(location: location, length: 0)).location
        var first = start
        while first < text.length, text.character(at: first) == 32 || text.character(at: first) == 9 { first += 1 }
        return location == first ? start : first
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

/// The small tidying done when a file is saved.
public enum TextCleanup {
    /// What to replace so no line ends in spaces and the text ends with one
    /// line break. Ranges are in UTF-16 units, in order.
    public static func changes(for text: String) -> [(range: NSRange, replacement: String)] {
        let units = Array(text.utf16)
        var changes: [(range: NSRange, replacement: String)] = []
        var spaces: Int?
        for (index, unit) in units.enumerated() {
            if unit == 32 || unit == 9 {
                if spaces == nil { spaces = index }
                continue
            }
            if unit == 10 || unit == 13, let start = spaces {
                changes.append((NSRange(location: start, length: index - start), ""))
            }
            spaces = nil
        }
        if let spaces { changes.append((NSRange(location: spaces, length: units.count - spaces), "")) }
        if !units.isEmpty, units.last != 10, units.last != 13 {
            let newline = text.contains("\r\n") ? "\r\n" : "\n"
            // After the spaces that go, if the last line has some.
            changes.append((NSRange(location: units.count, length: 0), newline))
        }
        return changes
    }
}
