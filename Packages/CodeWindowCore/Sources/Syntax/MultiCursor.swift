import Foundation

/// Several cursors at once: finding where they go and changing the text at
/// all of them.
public enum MultiCursor {
    // MARK: Editing

    /// Puts together the changes made at each cursor, all worked out against
    /// the same text. Returns the edits from the start of the text to its end,
    /// and where the cursors are once all of them are made.
    public static func combine(_ changes: [TypingChange]) -> (edits: [TextEdit], selections: [NSRange]) {
        var edits: [TextEdit] = [], selections: [NSRange] = []
        var delta = 0, end = 0
        for change in changes.sorted(by: { $0.edit.range.location < $1.edit.range.location }) {
            // Two cursors so close that their changes overlap become one.
            guard change.edit.range.location >= end else { continue }
            end = NSMaxRange(change.edit.range)
            selections.append(NSRange(location: change.selection.location + delta, length: change.selection.length))
            if change.edit.range.length > 0 || !change.edit.replacement.isEmpty { edits.append(change.edit) }
            delta += change.edit.replacement.utf16.count - change.edit.range.length
        }
        return (edits, selections)
    }

    /// Replaces each selection with a text, leaving a cursor after it.
    public static func replacing(_ selection: NSRange, with text: String) -> TypingChange {
        TypingChange(
            edit: TextEdit(range: selection, replacement: text),
            selection: NSRange(location: selection.location + text.utf16.count, length: 0))
    }

    /// Deletes the selection, or else the character before or after it.
    public static func deleting(_ selection: NSRange, in text: NSString, forward: Bool) -> TypingChange {
        var range = selection
        if range.length == 0 {
            if forward, range.location < text.length {
                range = text.rangeOfComposedCharacterSequence(at: range.location)
            } else if !forward, range.location > 0 {
                range = text.rangeOfComposedCharacterSequence(at: range.location - 1)
            }
        }
        return TypingChange(
            edit: TextEdit(range: range, replacement: ""), selection: NSRange(location: range.location, length: 0))
    }

    // MARK: Moving

    public enum Movement: Sendable {
        case left, right, wordLeft, wordRight, up, down, lineStart, lineEnd
    }

    /// Moves one cursor. `anchored` keeps the other end of its selection.
    public static func moving(
        _ selection: NSRange, _ movement: Movement, in text: NSString, selecting: Bool
    ) -> NSRange {
        let isForward = [.right, .wordRight, .down, .lineEnd].contains(movement)
        // Without Shift, an arrow first goes to that end of the selection.
        if !selecting, selection.length > 0, movement == .left || movement == .right {
            return NSRange(location: isForward ? NSMaxRange(selection) : selection.location, length: 0)
        }
        // The end that moves is the one in the direction of travel.
        let from = isForward ? NSMaxRange(selection) : selection.location
        let to = position(after: from, movement, in: text)
        guard selecting else { return NSRange(location: to, length: 0) }
        let anchor = isForward ? selection.location : NSMaxRange(selection)
        return NSRange(location: min(anchor, to), length: abs(anchor - to))
    }

    private static func position(after location: Int, _ movement: Movement, in text: NSString) -> Int {
        let line = text.lineRange(for: NSRange(location: location, length: 0))
        switch movement {
        case .left:
            return location > 0 ? text.rangeOfComposedCharacterSequence(at: location - 1).location : 0
        case .right:
            return location < text.length ? NSMaxRange(text.rangeOfComposedCharacterSequence(at: location)) : location
        case .wordLeft:
            var position = location
            while position > 0, !isWord(text, position - 1) { position -= 1 }
            while position > 0, isWord(text, position - 1) { position -= 1 }
            return position
        case .wordRight:
            var position = location
            while position < text.length, !isWord(text, position) { position += 1 }
            while position < text.length, isWord(text, position) { position += 1 }
            return position
        case .lineStart:
            return line.location
        case .lineEnd:
            return end(of: line, in: text)
        case .up, .down:
            let column = location - line.location
            let other: NSRange
            if movement == .up {
                guard line.location > 0 else { return 0 }
                other = text.lineRange(for: NSRange(location: line.location - 1, length: 0))
            } else {
                // Without an ending, this is the last line.
                guard end(of: line, in: text) < NSMaxRange(line) else { return text.length }
                other = text.lineRange(for: NSRange(location: NSMaxRange(line), length: 0))
            }
            return min(other.location + column, end(of: other, in: text))
        }
    }

    private static func end(of line: NSRange, in text: NSString) -> Int {
        var end = NSMaxRange(line)
        while end > line.location, [10, 13].contains(text.character(at: end - 1)) { end -= 1 }
        return end
    }

    // MARK: Words

    static func isWord(_ text: NSString, _ index: Int) -> Bool {
        guard index >= 0, index < text.length else { return false }
        // Half of a character outside the basic plane, such as an emoji.
        guard let scalar = Unicode.Scalar(text.character(at: index)) else { return false }
        return scalar.properties.isAlphabetic || ("0"..."9").contains(scalar) || scalar == "_" || scalar == "$"
    }

    /// The name at or just before a position.
    public static func word(in text: NSString, at location: Int) -> NSRange? {
        var start = location, end = location
        while isWord(text, start - 1) { start -= 1 }
        while isWord(text, end) { end += 1 }
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    /// Whether a range is one whole name.
    public static func isWholeWord(_ range: NSRange, in text: NSString) -> Bool {
        word(in: text, at: range.location) == range
    }

    /// Every place a text appears in a part of another.
    public static func occurrences(
        of needle: String, in text: NSString, within range: NSRange, wholeWords: Bool, limit: Int = 2000
    ) -> [NSRange] {
        var found: [NSRange] = []
        var rest = range
        while !needle.isEmpty, rest.length > 0, found.count < limit {
            let match = text.range(of: needle, options: .literal, range: rest)
            guard match.location != NSNotFound else { break }
            if !wholeWords || isWholeWord(match, in: text) { found.append(match) }
            rest = NSRange(location: NSMaxRange(match), length: NSMaxRange(range) - NSMaxRange(match))
        }
        return found
    }

    /// The next place the selected text appears that isn't selected yet,
    /// going round to the start of the file.
    public static func next(
        in text: NSString, after last: NSRange, selected: [NSRange], wholeWords: Bool
    ) -> NSRange? {
        let needle = text.substring(with: last)
        let after = NSRange(location: NSMaxRange(last), length: text.length - NSMaxRange(last))
        let before = NSRange(location: 0, length: NSMaxRange(last))
        for part in [after, before] {
            let found = occurrences(of: needle, in: text, within: part, wholeWords: wholeWords, limit: .max)
            if let match = found.first(where: { match in
                !selected.contains { NSIntersectionRange($0, match).length > 0 }
            }) { return match }
        }
        return nil
    }

    // MARK: Brackets

    /// The bracket beside the cursor and the one that goes with it. It looks
    /// only so far, so a huge file doesn't slow the cursor down.
    public static func matchingBrackets(in text: NSString, at cursor: Int, reach: Int = 20_000) -> (Int, Int)? {
        let opening: [unichar] = Array("([{".utf16), closing: [unichar] = Array(")]}".utf16)
        for position in [cursor, cursor - 1] where position >= 0 && position < text.length {
            let character = text.character(at: position)
            let step: Int, own: unichar, other: unichar
            if let index = opening.firstIndex(of: character) {
                (step, own, other) = (1, character, closing[index])
            } else if let index = closing.firstIndex(of: character) {
                (step, own, other) = (-1, character, opening[index])
            } else {
                continue
            }
            var depth = 0, index = position
            while index >= 0, index < text.length, abs(index - position) <= reach {
                let current = text.character(at: index)
                if current == own { depth += 1 }
                if current == other {
                    depth -= 1
                    if depth == 0 { return (position, index) }
                }
                index += step
            }
        }
        return nil
    }
}
