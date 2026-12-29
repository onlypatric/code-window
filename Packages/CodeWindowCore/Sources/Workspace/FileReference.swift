import Foundation

/// A place in a file as tools and assistants write it, such as `src/a.ts:12`.
public struct FileReference: Equatable, Sendable {
    public var path: String
    /// Both counted from 1.
    public var line: Int
    public var column: Int
    /// Where it was found in the text, in UTF-16 units.
    public var range: NSRange

    public init(path: String, line: Int, column: Int = 1, range: NSRange = NSRange()) {
        self.path = path
        self.line = line
        self.column = column
        self.range = range
    }

    /// Python's `File "a.py", line 3`, TypeScript's `a.ts(3,9)`, and the
    /// common `a.ts:3`, `a.ts:3:9` and `a.ts:3-8`.
    private static var pattern: NSRegularExpression {
        // Next.js folders have parentheses and brackets in their names.
        let path = #"(?:[\w@.~+\-\[\]()]*/)*[\w@.+\-\[\]]+\.[A-Za-z]\w{0,7}"#
        return try! NSRegularExpression(pattern:
            #"File "([^"\n]+)", line (\d+)|("# + path + #")(?::(\d+)(?::(\d+)|-\d+)?|\((\d+),(\d+)\))"#)
    }

    public static func find(in text: String) -> [FileReference] {
        let string = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: string.length)).compactMap { match in
            func group(_ index: Int) -> String? {
                let range = match.range(at: index)
                return range.location == NSNotFound ? nil : string.substring(with: range)
            }
            var range = match.range
            var path = group(1) ?? group(3) ?? ""
            // A parenthesis around the whole thing, as in a stack trace.
            while path.hasPrefix("("), !path.contains(")") {
                path.removeFirst()
                range = NSRange(location: range.location + 1, length: range.length - 1)
            }
            guard let line = (group(2) ?? group(4) ?? group(6)).flatMap({ Int($0) }) else { return nil }
            let column = (group(5) ?? group(7)).flatMap { Int($0) } ?? 1
            return FileReference(path: path, line: line, column: column, range: range)
        }
    }

    /// What was typed to find a file, split from a line at its end.
    public static func splitLine(from query: String) -> (name: String, line: Int?) {
        guard let match = query.wholeMatch(of: /(.*?)(?::|#L)(\d*)(?:(?:-L?|:)\d*)?/), !match.1.isEmpty
        else { return (query, nil) }
        return (String(match.1), Int(match.2))
    }
}
