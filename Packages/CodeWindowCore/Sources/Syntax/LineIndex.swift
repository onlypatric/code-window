import Foundation

/// Where each line of a text starts, kept up to date as the text changes.
public struct LineIndex: Sendable, Equatable {
    /// UTF-16 position of the first character of each line. Never empty.
    private(set) var starts: [Int]

    public var count: Int { starts.count }

    public init(_ text: String) {
        starts = [0] + Self.lineStarts(in: text, offset: 0)
    }

    /// The line containing a position, counting from 0.
    public func line(at location: Int) -> Int {
        var low = 0, high = starts.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if starts[middle] <= location { low = middle } else { high = middle }
        }
        return low
    }

    public func start(ofLine line: Int) -> Int { starts[line] }

    /// The position of a line and column, both counting from 0. Places past
    /// the end of the text, or of a line, end up at that end.
    public func location(line: Int, column: Int, length: Int) -> Int {
        guard line < starts.count else { return length }
        let end = line + 1 < starts.count ? starts[line + 1] - 1 : length
        return min(starts[max(0, line)] + max(0, column), end)
    }

    public mutating func apply(_ edit: TextEdit) {
        let end = edit.range.location + edit.range.length
        // Lines that start inside the replaced text, or right after it, go.
        let first = line(at: edit.range.location) + 1
        let last = line(at: end) + 1
        let delta = edit.replacement.utf16.count - edit.range.length
        if delta != 0 {
            for index in last..<starts.count { starts[index] += delta }
        }
        starts.replaceSubrange(first..<last, with: Self.lineStarts(in: edit.replacement, offset: edit.range.location))
    }

    private static func lineStarts(in text: String, offset: Int) -> [Int] {
        var result: [Int] = []
        var position = offset
        for unit in text.utf16 {
            position += 1
            if unit == 10 { result.append(position) }
        }
        return result
    }
}
