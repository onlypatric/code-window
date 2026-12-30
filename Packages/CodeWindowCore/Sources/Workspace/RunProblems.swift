import Foundation

/// Errors that a running program, such as a dev server, printed.
public enum RunProblems {
    public struct Found: Hashable, Sendable {
        /// Relative to the project.
        public let path: String
        /// Counted from 1.
        public let line: Int
        public let column: Int
        public let message: String
    }

    /// Reads the end of some output. `directory` is where the program ran;
    /// only files that are inside `root` count.
    public static func parse(_ output: String, root: URL, directory: URL) -> [Found] {
        var lines = output.suffix(30_000).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        // A server that has compiled again since is over what it said before.
        if let done = lines.lastIndex(where: { $0.contains("✓ Compiled") || $0.contains("compiled successfully") }) {
            lines.removeFirst(done + 1)
        }
        var found: [Found] = [], seen: Set<String> = []
        func add(_ file: String, _ line: Int, _ column: Int, _ message: String) {
            let base = root.plainPath
            let url = file.hasPrefix("/") ? URL(filePath: file)
                : directory.appending(path: file.hasPrefix("./") ? String(file.dropFirst(2)) : file)
            let full = url.standardizedFileURL.plainPath
            guard full.hasPrefix(base + "/"), FileManager.default.fileExists(atPath: full) else { return }
            let path = String(full.dropFirst(base.count + 1))
            guard !BuildOutput.contains(path), seen.insert("\(path):\(line)").inserted else { return }
            found.append(Found(path: path, line: line, column: column, message: message.trimmingCharacters(in: .whitespaces)))
        }
        func next(after index: Int) -> String {
            lines[(index + 1)...].prefix(4).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        }
        var python: (file: String, line: Int)?
        for (index, text) in lines.enumerated() {
            if let match = text.firstMatch(of: /File "([^"]+)", line (\d+)/) {
                if !match.1.contains("site-packages") { python = (String(match.1), Int(match.2) ?? 1) }
            } else if let frame = python, let match = text.wholeMatch(of: /[A-Za-z_][\w.]*(?:Error|Exception|Warning)\b.*/) {
                // The message comes after the last frame.
                add(frame.file, frame.line, 1, String(match.output))
                python = nil
            } else if let match = text.firstMatch(of: /(?:^|[\s(])((?!\()(?:\.{0,2}\/)?[\w@.+~\-\[\]()\/]+\.(?:[cm]?[jt]sx?|py|sh|css))[:(](\d+)[:,](\d+)\)?(?::?\s*(.*))?$/) {
                if match.1.contains("node_modules") { continue }
                var message = String(match.4 ?? "")
                if message.isEmpty { message = next(after: index) }
                // A stack frame's message is the error above it.
                if text.trimmingCharacters(in: .whitespaces).hasPrefix("at ") {
                    guard let error = lines[..<index].last(where: { $0.contains("Error") && !$0.hasPrefix(" ") }) else { continue }
                    message = error
                }
                add(String(match.1), Int(match.2) ?? 1, Int(match.3) ?? 1, message)
            }
        }
        return found
    }
}
