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

/// One run of changed lines, with what was there before.
public struct ChangeBlock: Equatable, Sendable {
    /// Lines in the old and new text, counted from 0.
    public var oldStart, newStart: Int
    public var old, new: [String]

    public static func between(_ old: String, and new: String) -> [ChangeBlock] {
        let old = lines(old), new = lines(new)
        var removed: Set<Int> = [], inserted: Set<Int> = []
        for change in new.difference(from: old) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var blocks: [ChangeBlock] = []
        var i = 0, j = 0
        while i < old.count || j < new.count {
            var block = ChangeBlock(oldStart: i, newStart: j, old: [], new: [])
            while i < old.count, removed.contains(i) { block.old.append(old[i]); i += 1 }
            while j < new.count, inserted.contains(j) { block.new.append(new[j]); j += 1 }
            if block.old.isEmpty, block.new.isEmpty { i += 1; j += 1 } else { blocks.append(block) }
        }
        return blocks
    }

    /// Whether a line of the new text is in it, or lines went just before it.
    public func touches(_ line: Int) -> Bool {
        new.isEmpty ? line == newStart || line == newStart - 1 : (newStart..<newStart + new.count).contains(line)
    }

    /// Each with its line ending, so a missing last one is a difference too.
    static func lines(_ text: String) -> [String] {
        var result: [String] = [], current = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            current.append(scalar)
            if scalar == "\n" { result.append(String(current)); current = .init() }
        }
        if !current.isEmpty { result.append(String(current)) }
        return result
    }

    /// A patch that makes just this change to the old text.
    public func patch(path: String, old text: String) -> String {
        let all = Self.lines(text)
        let before = all[max(0, oldStart - 3)..<oldStart]
        let end = oldStart + old.count
        let after = all[end..<min(all.count, end + 3)]
        func written(_ mark: String, _ line: String) -> String {
            mark + line + (line.hasSuffix("\n") ? "" : "\n\\ No newline at end of file\n")
        }
        let oldCount = before.count + old.count + after.count, newCount = before.count + new.count + after.count
        let first = max(0, oldStart - 3)
        var patch = "--- a/\(path)\n+++ b/\(path)\n@@ -\(oldCount == 0 ? 0 : first + 1),\(oldCount) +\(newCount == 0 ? 0 : first + 1),\(newCount) @@\n"
        patch += before.map { written(" ", $0) }.joined()
        patch += old.map { written("-", $0) }.joined()
        patch += new.map { written("+", $0) }.joined()
        patch += after.map { written(" ", $0) }.joined()
        return patch
    }
}
