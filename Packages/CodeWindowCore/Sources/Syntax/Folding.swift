import Foundation

/// Blocks that can be folded away, found from indentation, so it works the
/// same in every language.
public enum Folding {
    /// Columns of leading space, or nil for a blank line.
    public static func indent(of line: Substring, tabWidth: Int = 4) -> Int? {
        var columns = 0
        for character in line {
            if character == " " { columns += 1 } else if character == "\t" { columns += tabWidth - columns % tabWidth }
            else if character.isNewline { return nil } else { return columns }
        }
        return nil
    }

    /// The last line of the block that `line` opens, or nil if it opens none.
    /// Blank lines at the end stay out of it.
    public static func end(of line: Int, indents: [Int?]) -> Int? {
        guard indents.indices.contains(line), let own = indents[line] else { return nil }
        var last: Int?
        for next in (line + 1)..<indents.count {
            guard let indent = indents[next] else { continue }
            if indent <= own { break }
            last = next
        }
        return last
    }

    /// The lines that open the blocks around `line`, the outermost first.
    public static func enclosing(_ line: Int, indents: [Int?]) -> [Int] {
        guard indents.indices.contains(line) else { return [] }
        // A blank line belongs where the next one does.
        var level = indents[line...].lazy.compactMap(\.self).first ?? 0
        var found: [Int] = []
        var index = line - 1
        while index >= 0, level > 0 {
            if let indent = indents[index], indent < level {
                found.append(index)
                level = indent
            }
            index -= 1
        }
        return found.reversed()
    }
}
