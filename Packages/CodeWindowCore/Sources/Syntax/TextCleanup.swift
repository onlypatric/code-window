import Foundation

/// The small tidying done when a file is saved.
public enum TextCleanup {
    /// What to replace so no line ends in spaces and the text ends with one
    /// line break. Ranges are in UTF-16 units, in order.
    /// `lineEnding` of `lf` or `crlf` rewrites every line break as that one.
    public static func changes(
        for text: String, trim: Bool = true, finalNewline: Bool = true, lineEnding: String? = nil
    ) -> [(range: NSRange, replacement: String)] {
        let ending = lineEnding.map { $0 == "crlf" ? "\r\n" : "\n" }
        let units = Array(text.utf16)
        var changes: [(range: NSRange, replacement: String)] = []
        var spaces: Int?
        for (index, unit) in units.enumerated() {
            if unit == 32 || unit == 9 {
                if spaces == nil { spaces = index }
                continue
            }
            if unit == 10 || unit == 13, trim, let start = spaces {
                changes.append((NSRange(location: start, length: index - start), ""))
            }
            spaces = nil
            guard let ending else { continue }
            if unit == 13, index + 1 < units.count, units[index + 1] == 10 {
                if ending == "\n" { changes.append((NSRange(location: index, length: 1), "")) }
            } else if unit == 10, ending == "\r\n", index == 0 || units[index - 1] != 13 {
                changes.append((NSRange(location: index, length: 1), ending))
            }
        }
        if trim, let spaces { changes.append((NSRange(location: spaces, length: units.count - spaces), "")) }
        if finalNewline, !units.isEmpty, units.last != 10, units.last != 13 {
            let newline = ending ?? (text.contains("\r\n") ? "\r\n" : "\n")
            // After the spaces that go, if the last line has some.
            changes.append((NSRange(location: units.count, length: 0), newline))
        }
        return changes
    }
}
