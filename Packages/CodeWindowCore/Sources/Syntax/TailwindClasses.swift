import Foundation

/// Reading Tailwind's class names in markup.
public enum TailwindClasses {
    private static let colored: Set<Substring> = [
        "bg", "text", "border", "ring", "fill", "stroke", "from", "via", "to", "outline", "decoration", "accent", "caret",
        "shadow", "divide", "placeholder",
    ]

    /// The color a class such as `md:hover:bg-red-500/50` names.
    public static func colorName(of name: Substring, among colors: Set<String>) -> String? {
        let utility = name.split(separator: ":").last?.split(separator: "/").first ?? ""
        let parts = utility.split(separator: "-")
        guard parts.count > 1, colored.contains(parts[0]) else { return nil }
        return (1..<parts.count).map { parts[$0...].joined(separator: "-") }.first(where: colors.contains)
    }

    /// Where the class being typed at the end of a line's text starts, in
    /// UTF-16 units, when the text is inside a list of classes.
    public static func classStart(in line: String) -> Int? {
        let opening = #"(?:\bclass(?:Name)?\s*=\s*\{?\s*["'`]|\b(?:cn|clsx|cva|twMerge|classNames)\((?:[^()]*?,)?\s*["'`])[^"'`{}]*$"#
        guard line.range(of: opening, options: .regularExpression) != nil,
              let break_ = line.lastIndex(where: { " \"'`:".contains($0) }) else { return nil }
        return line.utf16.distance(from: line.startIndex, to: line.index(after: break_))
    }

    /// The classes that fit what's typed: those starting with it first.
    public static func matches(_ typed: String, in classes: [String], limit: Int = 100) -> [String] {
        var starting: [String] = [], containing: [String] = []
        for name in classes {
            if name.hasPrefix(typed) { starting.append(name) } else if containing.count < limit, name.contains(typed) { containing.append(name) }
            if starting.count == limit { break }
        }
        return Array((starting.sorted { ($0.count, $0) < ($1.count, $1) } + containing).prefix(limit))
    }
}
