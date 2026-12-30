import Foundation

/// A problem a command line checker found somewhere in the project.
public struct CheckedProblem: Hashable, Sendable {
    public enum Severity: Int, Sendable { case error, warning }
    public enum Checker: Sendable { case typescript, ty, ruff, shellcheck, eslint }

    /// Relative to the project.
    public let path: String
    /// Both counted from 1.
    public let line: Int
    public let column: Int
    public let severity: Severity
    public let message: String
    public let code: String

    /// Reads what a checker printed, with paths relative to the folder it ran
    /// in, which is `folder` inside the project.
    public static func parse(_ output: String, from checker: Checker, in folder: String = "") -> [CheckedProblem] {
        let pattern = switch checker {
        case .typescript: /^(.+?)\((\d+),(\d+)\): (error|warning) (TS\d+): (.*)$/
        case .ty: /^(.+?):(\d+):(\d+): (error|warning)\[([a-z0-9-]+)\] (.*)$/
        // Ruff says nothing about severity.
        case .ruff: /^(.+?):(\d+):(\d+): ()([A-Z]+\d+|invalid-syntax):? (?:\[\*\] )?(.*)$/
        // `shellcheck -f gcc`, which puts the code at the end.
        case .shellcheck: /^(.+?):(\d+):(\d+): (error|warning|note): (.*) \[(SC\d+)\]$/
        case .eslint: /^$^()()()()()()/
        }
        if checker == .eslint { return parseESLint(output, in: folder) }
        return output.split(whereSeparator: \.isNewline).compactMap { text in
            guard let match = String(text).wholeMatch(of: pattern),
                  let line = Int(match.2), let column = Int(match.3) else { return nil }
            let isShell = checker == .shellcheck
            let code = String(isShell ? match.6 : match.5)
            // Code that can't run, rather than a matter of style.
            let breaks = code.hasPrefix("F82") || code.hasPrefix("E9") || code == "invalid-syntax"
            let severity: Severity = match.4 == "error" || (checker == .ruff && breaks) ? .error : .warning
            var path = String(match.1)
            if !folder.isEmpty { path = folder + "/" + path }
            return CheckedProblem(path: path, line: line, column: column, severity: severity,
                                  message: String(isShell ? match.5 : match.6), code: code)
        }
    }

    private struct ESLintFile: Decodable {
        struct Message: Decodable {
            let line: Int?
            let column: Int?
            let severity: Int
            let message: String
            let ruleId: String?
        }
        let filePath: String
        let messages: [Message]
    }

    /// `eslint -f json`, whose paths are absolute.
    private static func parseESLint(_ output: String, in folder: String) -> [CheckedProblem] {
        // Warnings from Node itself can come before the report.
        guard let start = output.firstIndex(of: "["),
              let files = try? JSONDecoder().decode([ESLintFile].self, from: Data(output[start...].utf8))
        else { return [] }
        return files.flatMap { file in
            file.messages.map { message in
                CheckedProblem(path: file.filePath, line: message.line ?? 1, column: message.column ?? 1,
                               severity: message.severity > 1 ? .error : .warning, message: message.message,
                               code: message.ruleId ?? "")
            }
        }
    }

    /// The same problem with its path relative to the project.
    public func relative(to root: String) -> CheckedProblem {
        guard path.hasPrefix(root + "/") else { return self }
        return CheckedProblem(path: String(path.dropFirst(root.count + 1)), line: line, column: column,
                              severity: severity, message: message, code: code)
    }
}

/// What ESLint says about one file as it's being written.
public struct LintMessage: Equatable, Sendable {
    public struct Fix: Equatable, Sendable {
        public var title: String
        /// In UTF-16 units of the text that was checked.
        public var range: NSRange
        public var text: String
        /// The rule's own fix, which keeps what the code does. A suggestion may not.
        public var isSafe: Bool
    }

    /// Counted from 1; the end is just after the last character.
    public var line, column, endLine, endColumn: Int
    public var isError: Bool
    public var message: String
    public var rule: String
    /// The first is the rule's own fix, if it has one.
    public var fixes: [Fix]

    private struct Report: Decodable {
        struct Message: Decodable {
            struct Change: Decodable { let range: [Int]; let text: String }
            struct Suggestion: Decodable { let desc: String?; let fix: Change? }
            let line, column, endLine, endColumn: Int?
            let severity: Int
            let message: String
            let ruleId: String?
            let fix: Change?
            let suggestions: [Suggestion]?
        }
        let messages: [Message]
    }

    /// Reads `shellcheck -f json1`.
    public static func parseShellCheck(_ output: String) -> [LintMessage]? {
        struct Report: Decodable {
            struct Comment: Decodable {
                let line, column, endLine, endColumn, code: Int
                let level, message: String
            }
            let comments: [Comment]
        }
        guard let report = try? JSONDecoder().decode(Report.self, from: Data(output.utf8)) else { return nil }
        return report.comments.map {
            LintMessage(line: $0.line, column: $0.column, endLine: $0.endLine, endColumn: $0.endColumn,
                        isError: $0.level == "error", message: $0.message, rule: "SC\($0.code)", fixes: [])
        }
    }

    /// Reads `eslint -f json` for a single file.
    public static func parse(_ output: String) -> [LintMessage]? {
        guard let start = output.firstIndex(of: "["),
              let reports = try? JSONDecoder().decode([Report].self, from: Data(output[start...].utf8)) else { return nil }
        return reports.flatMap(\.messages).map { message in
            func fix(_ change: Report.Message.Change?, _ title: String, isSafe: Bool = false) -> Fix? {
                guard let change, change.range.count == 2, change.range[0] <= change.range[1] else { return nil }
                return Fix(title: title, range: NSRange(location: change.range[0], length: change.range[1] - change.range[0]), text: change.text, isSafe: isSafe)
            }
            let own = fix(message.fix, "Fix: " + message.message, isSafe: true)
            let others = (message.suggestions ?? []).compactMap { fix($0.fix, $0.desc ?? message.message) }
            let line = message.line ?? 1, column = message.column ?? 1
            return LintMessage(line: line, column: column, endLine: message.endLine ?? line, endColumn: message.endColumn ?? column + 1,
                               isError: message.severity > 1, message: message.message, rule: message.ruleId ?? "",
                               fixes: [own].compactMap(\.self) + others)
        }
    }
}
