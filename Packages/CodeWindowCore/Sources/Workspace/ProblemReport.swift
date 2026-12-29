import Foundation

/// Problems and failed runs as text to paste to an AI assistant, with enough
/// around them to act on.
public enum ProblemReport {
    public struct Item: Equatable, Sendable {
        public var path: String
        public var line: Int
        public var column: Int
        public var isError: Bool
        public var message: String
        public var code: String
        /// The line of code it's about.
        public var source: String

        public init(path: String, line: Int, column: Int, isError: Bool, message: String, code: String = "", source: String = "") {
            self.path = path
            self.line = line
            self.column = column
            self.isError = isError
            self.message = message
            self.code = code
            self.source = source
        }
    }

    public static func text(for items: [Item]) -> String {
        let entries = items.sorted { ($0.path, $0.line, $0.column) < ($1.path, $1.line, $1.column) }.map { item in
            var text = "\(item.path):\(item.line):\(item.column) \(item.isError ? "error" : "warning")"
            if !item.code.isEmpty { text += " \(item.code)" }
            text += ": " + item.message.replacingOccurrences(of: "\n", with: "\n  ")
            let source = item.source.trimmingCharacters(in: .whitespacesAndNewlines)
            if !source.isEmpty { text += "\n    " + String(source.prefix(200)) }
            return text
        }
        let title = items.count == 1 ? "Fix this problem:" : "Fix these \(items.count) problems:"
        return title + "\n\n" + entries.joined(separator: "\n\n") + "\n"
    }

    /// A run that didn't work, with the end of what it printed.
    public static func text(command: String, exitStatus: Int32?, output: String) -> String {
        let limit = 20_000
        let shown = output.count > limit ? "…\n" + output.suffix(limit) : output
        let ended = exitStatus.map { "exited with status \($0)" } ?? "is still running"
        // Longer than any fence inside, so the output can't end it.
        var fence = "```"
        while shown.contains(fence) { fence += "`" }
        return "I ran `\(command)` and it \(ended):\n\n\(fence)\n\(shown.trimmingCharacters(in: .newlines))\n\(fence)\n"
    }
}
