import Foundation

/// Chooses which completions fit what's typed, and in what order. It runs
/// here rather than on the server, so the list follows every key at once.
public enum CompletionFilter {
    public static func rank(_ items: [CompletionItem], typed: String, limit: Int = 200) -> [CompletionItem] {
        let query = Array(typed.lowercased().utf16), exact = Array(typed.utf16)
        var found: [(item: CompletionItem, tier: Int, index: Int)] = []
        for (index, item) in items.enumerated() {
            let text = Array((item.filterText ?? item.label).utf16)
            guard let tier = tier(text, exact: exact, query: query) else { continue }
            found.append((item, tier, index))
        }
        found.sort { first, second in
            if first.tier != second.tier { return first.tier < second.tier }
            if (first.item.preselect == true) != (second.item.preselect == true) { return first.item.preselect == true }
            let order = (first.item.sortText ?? first.item.label, second.item.sortText ?? second.item.label)
            if order.0 != order.1 { return order.0 < order.1 }
            return first.index < second.index
        }
        return found.prefix(limit).map(\.item)
    }

    /// Lower is better: the same start, the same start in another case, the
    /// start of a later word, or only all letters in order.
    private static func tier(_ text: [UInt16], exact: [UInt16], query: [UInt16]) -> Int? {
        if query.isEmpty { return 0 }
        if text.starts(with: exact) { return text.count == exact.count ? 0 : 1 }
        let lower = text.map(lowercase)
        if lower.starts(with: query) { return 2 }
        var position = 0, onlyWordStarts = true
        for letter in query {
            guard let next = lower[position...].firstIndex(of: letter) else { return nil }
            let isStart = next == 0 || !isLetter(text[next - 1]) || (isUpper(text[next]) && !isUpper(text[next - 1]))
            if next != position || position == 0, !isStart { onlyWordStarts = false }
            position = next + 1
        }
        // Letters all over a long name are rarely what's meant.
        if !onlyWordStarts, let first = query.first, lower.first != first, query.count < 3 { return nil }
        return onlyWordStarts ? 3 : 4
    }

    private static func lowercase(_ unit: UInt16) -> UInt16 { isUpper(unit) ? unit + 32 : unit }
    private static func isUpper(_ unit: UInt16) -> Bool { (65...90).contains(unit) }
    private static func isLetter(_ unit: UInt16) -> Bool { isUpper(unit) || (97...122).contains(unit) || unit > 127 }
}

extension Edit {
    /// Applies edits, which all refer to the original text, in one go.
    public static func apply(_ edits: [Edit], to text: String) -> String {
        let string = NSMutableString(string: text)
        var starts = [0]
        for (index, unit) in text.utf16.enumerated() where unit == 10 { starts.append(index + 1) }
        func location(_ position: Position) -> Int {
            guard position.line < starts.count else { return string.length }
            let end = position.line + 1 < starts.count ? starts[position.line + 1] - 1 : text.utf16.count
            return min(starts[position.line] + position.character, end)
        }
        let ranges = edits.enumerated().map { index, edit in
            let start = location(edit.range.start), end = max(start, location(edit.range.end))
            return (range: NSRange(location: start, length: end - start), text: edit.newText, index: index)
        }
        // From the end, so earlier places stay valid. Insertions at the same
        // place keep their order.
        for edit in ranges.sorted(by: { ($0.range.location, $0.index) > ($1.range.location, $1.index) }) {
            string.replaceCharacters(in: edit.range, with: edit.text)
        }
        return string as String
    }
}
