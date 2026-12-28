import Foundation

/// Every file in a workspace, prepared for searching by name.
public struct FileIndex: Sendable {
    /// One file. Paths are relative to the workspace.
    struct Entry: Sendable {
        let path: String
        let bytes: [UInt8]
        let lowercased: [UInt8]
        /// Where the file name starts in `bytes`.
        let nameStart: Int
    }

    public struct Match: Sendable, Equatable {
        public let path: String
        let score: Int
    }

    let entries: [Entry]
    public var count: Int { entries.count }

    /// Folders that are never searched.
    public static let skippedFolders = FileItem.namesHiddenByDefault.union([".venv", "venv"])

    public init(paths: some Sequence<String>) {
        entries = paths.map { path in
            let bytes = Array(path.utf8)
            return Entry(
                path: path, bytes: bytes, lowercased: bytes.map(Self.lowercase),
                nameStart: (bytes.lastIndex(of: UInt8(ascii: "/")) ?? -1) + 1)
        }
    }

    /// Reads the names of all files in `root`. Links aren't followed.
    public init(root: URL) { self.init(paths: Self.paths(in: root)) }

    /// The paths of all files in `root`, relative to it.
    public static func paths(in root: URL) -> [String] {
        let prefixLength = root.plainPath.utf8.count + 1
        var paths: [String] = []
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey])
        while let url = enumerator?.nextObject() as? URL {
            if Task.isCancelled { break }
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDirectory {
                if Self.skippedFolders.contains(url.lastPathComponent) { enumerator?.skipDescendants() }
            } else if url.lastPathComponent != ".DS_Store" {
                paths.append(String(decoding: url.plainPath.utf8.dropFirst(prefixLength), as: UTF8.self))
            }
        }
        return paths
    }

    /// The best matches for what was typed, best first. The letters must all
    /// appear in order, but not next to each other: `apptsx` finds `App.tsx`.
    public func matches(for query: String, limit: Int = 50) -> [Match] {
        let query = query.utf8.filter { $0 != UInt8(ascii: " ") }.map(Self.lowercase)
        guard !query.isEmpty else { return [] }

        var found: [Match] = []
        for entry in entries {
            // A match in the name alone beats one spread over the folders.
            if let score = Self.score(query, in: entry, from: entry.nameStart) {
                found.append(Match(path: entry.path, score: score + 1000))
            } else if entry.nameStart > 0, let score = Self.score(query, in: entry, from: 0) {
                found.append(Match(path: entry.path, score: score))
            }
        }
        found.sort { first, second in
            if first.score != second.score { return first.score > second.score }
            if first.path.utf8.count != second.path.utf8.count {
                return first.path.utf8.count < second.path.utf8.count
            }
            return first.path < second.path
        }
        return Array(found.prefix(limit))
    }

    /// How well `query` fits, or nil if a letter is missing. Finds where the
    /// match ends, then walks back from there for the tightest fit.
    private static func score(_ query: [UInt8], in entry: Entry, from start: Int) -> Int? {
        let text = entry.lowercased
        var position = start, matched = 0
        while position < text.count {
            if text[position] == query[matched] {
                matched += 1
                if matched == query.count { break }
            }
            position += 1
        }
        guard matched == query.count else { return nil }

        var score = 0, remaining = query.count - 1, previous = -1
        while remaining >= 0 {
            if text[position] == query[remaining] {
                score += 10
                if position == previous - 1 { score += 15 }
                if isWordStart(position, in: entry.bytes) { score += 12 }
                if position == start { score += 10 }
                previous = position
                remaining -= 1
            } else {
                score -= 1
            }
            position -= 1
        }
        // Between equal fits, prefer the shorter name.
        return score - (text.count - start) / 4
    }

    private static func isWordStart(_ position: Int, in bytes: [UInt8]) -> Bool {
        guard position > 0 else { return true }
        let previous = bytes[position - 1], current = bytes[position]
        if !isLetterOrDigit(previous) { return isLetterOrDigit(current) }
        return isUppercase(current) && !isUppercase(previous)
    }

    private static func lowercase(_ byte: UInt8) -> UInt8 { isUppercase(byte) ? byte + 32 : byte }
    private static func isUppercase(_ byte: UInt8) -> Bool { (65...90).contains(byte) }
    private static func isLetterOrDigit(_ byte: UInt8) -> Bool {
        isUppercase(byte) || (97...122).contains(byte) || (48...57).contains(byte) || byte >= 128
    }
}
