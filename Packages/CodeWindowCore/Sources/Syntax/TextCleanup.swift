import Foundation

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
