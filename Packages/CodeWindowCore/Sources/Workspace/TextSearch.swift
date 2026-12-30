import Foundation

/// Finds text in many files.
public enum TextSearch {
    public struct Query: Equatable, Sendable {
        public var text: String
        public var matchesCase = false
        public var wholeWords = false
        public var isRegex = false

        public init(text: String, matchesCase: Bool = false, wholeWords: Bool = false, isRegex: Bool = false) {
            self.text = text
            self.matchesCase = matchesCase
            self.wholeWords = wholeWords
            self.isRegex = isRegex
        }

        /// Nil if a regular expression isn't valid.
        var expression: NSRegularExpression? {
            var pattern = isRegex ? text : NSRegularExpression.escapedPattern(for: text)
            // Not \b, which would never match next to a symbol such as `$x`.
            if wholeWords { pattern = "(?<![\\w])(?:\(pattern))(?![\\w])" }
            return try? NSRegularExpression(
                pattern: pattern, options: matchesCase ? [.anchorsMatchLines] : [.anchorsMatchLines, .caseInsensitive])
        }

        public var isValid: Bool { expression != nil }
    }

    public struct Match: Equatable, Sendable, Identifiable {
        /// Where it is in the file, in UTF-16 units as in `NSString`.
        public let range: NSRange
        /// Counting from 1.
        public let line: Int
        /// The line around it, shortened, and where the match is in that.
        public let preview: String
        public let previewRange: Range<String.Index>

        public var id: Int { range.location }
    }

    public struct FileResult: Equatable, Sendable, Identifiable {
        public let path: String
        public let matches: [Match]
        public var id: String { path }
    }

    public struct Results: Equatable, Sendable {
        public var files: [FileResult] = []
        /// There were more matches than the limit.
        public var isCut = false
        public var count: Int { files.reduce(0) { $0 + $1.matches.count } }
        public init() {}
    }

    /// The text with every match replaced. With a regular expression `$1` and
    /// the like stand for its groups; otherwise the replacement is taken as is.
    public static func replacing(_ text: String, _ query: Query, with replacement: String) -> String {
        guard !query.text.isEmpty, let expression = query.expression else { return text }
        let template = query.isRegex ? replacement : NSRegularExpression.escapedTemplate(for: replacement)
        return expression.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: text.utf16.count), withTemplate: template)
    }

    /// Bigger files are skipped. They're rarely written by hand.
    static let largestFile = 3_000_000

    /// Searches files, given by paths relative to `root`.
    ///
    /// - Parameter openTexts: Contents to use instead of the disk, for files
    ///   with unsaved changes, by relative path.
    @concurrent
    public static func run(
        _ query: Query, in root: URL, paths: [String], openTexts: [String: String] = [:], limit: Int = 2000
    ) async -> Results {
        guard !query.text.isEmpty, let expression = query.expression else { return Results() }
        let searcher = Searcher(expression: expression, limit: limit)

        // Files in groups, as starting a task for each would cost more than reading.
        let size = 64
        let found = await withTaskGroup(of: (Int, [FileResult]).self) { group in
            let starts = Array(stride(from: 0, to: paths.count, by: size))
            var next = 0, results: [Int: [FileResult]] = [:], count = 0

            func add() {
                guard next < starts.count, count <= limit, !Task.isCancelled else { return }
                let index = next, start = starts[next]
                next += 1
                group.addTask {
                    var found: [FileResult] = []
                    for path in paths[start..<min(start + size, paths.count)] {
                        if Task.isCancelled { break }
                        guard let text = openTexts[path] ?? read(root.appending(path: path, directoryHint: .notDirectory)) else { continue }
                        let matches = searcher.matches(in: text)
                        if !matches.isEmpty { found.append(FileResult(path: path, matches: matches)) }
                    }
                    return (index, found)
                }
            }
            for _ in 0..<ProcessInfo.processInfo.activeProcessorCount { add() }
            for await (index, files) in group {
                results[index] = files
                count += files.reduce(0) { $0 + $1.matches.count }
                add()
            }
            return results.sorted { $0.key < $1.key }.flatMap(\.value)
        }

        var results = Results(), count = 0
        for file in found {
            let room = limit - count
            if file.matches.count > room {
                results.isCut = true
                if room > 0 { results.files.append(FileResult(path: file.path, matches: Array(file.matches.prefix(room)))) }
                break
            }
            results.files.append(file)
            count += file.matches.count
        }
        return results
    }

    /// A place found by something else, such as a language server. Lines and
    /// columns count from 0.
    public struct Place: Sendable, Hashable {
        public var line: Int, column: Int, endLine: Int, endColumn: Int
        public init(line: Int, column: Int, endLine: Int, endColumn: Int) {
            self.line = line
            self.column = column
            self.endLine = endLine
            self.endColumn = endColumn
        }
    }

    /// Shows places in files the same way as search results.
    @concurrent
    public static func results(
        for places: [String: [Place]], in root: URL, openTexts: [String: String] = [:]
    ) async -> Results {
        var results = Results()
        let searcher = Searcher(expression: NSRegularExpression(), limit: 0)
        for (path, places) in places.sorted(by: { $0.key.localizedStandardCompare($1.key) == .orderedAscending }) {
            let url = path.hasPrefix("/") ? URL(filePath: path) : root.appending(path: path, directoryHint: .notDirectory)
            guard let text = openTexts[path] ?? read(url) else { continue }
            let string = text as NSString
            var starts = [0]
            for (index, unit) in text.utf16.enumerated() where unit == 10 { starts.append(index + 1) }
            let matches = Set(places).sorted { ($0.line, $0.column) < ($1.line, $1.column) }.compactMap { place -> Match? in
                guard place.line < starts.count, place.endLine < starts.count else { return nil }
                let start = min(starts[place.line] + place.column, string.length)
                let end = min(max(start, starts[place.endLine] + place.endColumn), string.length)
                return searcher.match(NSRange(location: start, length: end - start), line: place.line + 1, in: string)
            }
            if !matches.isEmpty { results.files.append(FileResult(path: path, matches: matches)) }
        }
        return results
    }

    /// The text of a file, or nil if it's too big or not text.
    private static func read(_ url: URL) -> String? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              size.isRegularFile == true, (size.fileSize ?? 0) <= largestFile,
              let data = try? Data(contentsOf: url), !data.prefix(8000).contains(0) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// `NSRegularExpression` can be used from many threads at once.
    private struct Searcher: @unchecked Sendable {
        let expression: NSRegularExpression
        let limit: Int

        func matches(in text: String) -> [Match] {
            let string = text as NSString
            var matches: [Match] = []
            var line = 1, counted = 0
            expression.enumerateMatches(in: text, range: NSRange(location: 0, length: string.length)) { result, _, stop in
                guard let range = result?.range, range.length > 0 else { return }
                // Counting goes on from the last match, so a file is read once.
                var position = counted
                while position < range.location {
                    let next = string.range(of: "\n", options: .literal, range: NSRange(location: position, length: range.location - position))
                    if next.location == NSNotFound { break }
                    line += 1
                    position = NSMaxRange(next)
                }
                counted = range.location
                matches.append(match(range, line: line, in: string))
                if matches.count > limit { stop.pointee = true }
            }
            return matches
        }

        /// Cuts a readable piece out of the line, starting a little before
        /// the match if it's far to the right.
        func match(_ range: NSRange, line: Int, in string: NSString) -> Match {
            var lineRange = string.lineRange(for: NSRange(location: range.location, length: 0))
            while lineRange.length > 0, [10, 13].contains(string.character(at: NSMaxRange(lineRange) - 1)) { lineRange.length -= 1 }
            var start = lineRange.location
            while start < range.location, [9, 32].contains(string.character(at: start)) { start += 1 }
            var prefix = ""
            if range.location - start > 40 {
                start = string.rangeOfComposedCharacterSequence(at: range.location - 30).location
                prefix = "…"
            }
            let matchEnd = min(NSMaxRange(range), NSMaxRange(lineRange), range.location + 200)
            let end = max(matchEnd, min(NSMaxRange(lineRange), start + 200))
            let before = prefix + string.substring(with: NSRange(location: start, length: range.location - start))
            let found = string.substring(with: NSRange(location: range.location, length: max(0, matchEnd - range.location)))
            let after = string.substring(with: NSRange(location: matchEnd, length: end - matchEnd))
            let preview = before + found + after
            let from = preview.utf16.index(preview.startIndex, offsetBy: before.utf16.count)
            let to = preview.utf16.index(from, offsetBy: found.utf16.count)
            return Match(range: range, line: line, preview: preview, previewRange: from..<to)
        }
    }
}
