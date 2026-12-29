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
