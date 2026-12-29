import Foundation

/// Which lines of a text differ from an earlier version, counted from 0.
public struct LineChanges: Equatable, Sendable {
    public enum Kind: Sendable { case added, modified }

    public private(set) var lines: [Int: Kind] = [:]
    /// Lines that now stand where others were removed. It can be one past the
    /// last line.
    public private(set) var removedBefore: Set<Int> = []

    public var isEmpty: Bool { lines.isEmpty && removedBefore.isEmpty }

    public init() {}

    public init(from old: String, to new: String) {
        let old = Self.split(old), new = Self.split(new)
        var removed: Set<Int> = [], inserted: Set<Int> = []
        for change in new.difference(from: old) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        // Walks both versions together. Lines removed and added in one place
        // are lines that changed.
        var i = 0, j = 0
        while i < old.count || j < new.count {
            var gone = 0, added: [Int] = []
            while i < old.count, removed.contains(i) { gone += 1; i += 1 }
            while j < new.count, inserted.contains(j) { added.append(j); j += 1 }
            for line in added { lines[line] = gone > 0 ? .modified : .added }
            if gone > 0, added.isEmpty { removedBefore.insert(j) }
            if gone == 0, added.isEmpty { i += 1; j += 1 }
        }
    }

    /// The first line of each run of changes, in order.
    public var starts: [Int] {
        let changed = lines.keys.filter { lines[$0 - 1] == nil }
        return Set(changed).union(removedBefore.filter { lines[$0] == nil }).sorted()
    }

    /// Without line endings, so Windows ones don't count as a change.
    private static func split(_ text: String) -> [String] {
        var parts = text.utf8.split(separator: 10, omittingEmptySubsequences: false).map { line in
            String(decoding: line.last == 13 ? line.dropLast() : line, as: UTF8.self)
        }
        if parts.last?.isEmpty == true { parts.removeLast() }
        return parts
    }
}
