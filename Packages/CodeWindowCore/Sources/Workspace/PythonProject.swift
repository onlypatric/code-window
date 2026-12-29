import Foundation

/// What the editor needs to know to run and tidy Python.
public enum PythonProject {
    /// The virtual environments directly inside a folder.
    public static func environments(in folder: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.plainPath)) ?? []
        return names.sorted().compactMap { name in
            let environment = folder.appending(path: name, directoryHint: .isDirectory)
            let python = environment.appending(path: "bin/python", directoryHint: .notDirectory)
            return FileManager.default.isExecutableFile(atPath: python.plainPath) ? environment : nil
        }
    }

    /// The pytest name of the test around a line, counted from 0, such as
    /// `TestCart::test_total`.
    public static func test(at line: Int, in text: String) -> String? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard !lines.isEmpty else { return nil }
        var names: [String] = []
        // Only blocks indented less than this can be around the line.
        var limit = Int.max
        for index in stride(from: min(max(line, 0), lines.count - 1), through: 0, by: -1) {
            let text = lines[index]
            let indent = text.prefix { $0 == " " || $0 == "\t" }.count
            let code = text.dropFirst(indent)
            guard !code.isEmpty, !code.hasPrefix("#"), !code.hasPrefix("@"), !code.hasPrefix(")") else { continue }
            if let match = code.prefixMatch(of: /(?:async\s+)?def\s+(test\w*)|class\s+(Test\w*)/), indent < limit {
                names.insert(String(match.1 ?? match.2 ?? ""), at: 0)
                limit = indent
            } else if indent < limit, index != line {
                // A line further out ends every block inside it.
                limit = code.prefixMatch(of: /(?:async\s+)?def\s|class\s/) != nil ? indent : min(limit, indent + 1)
            }
            if limit == 0 { break }
        }
        return names.isEmpty ? nil : names.joined(separator: "::")
    }

    /// Sorts the imports and formats, without touching the file. Nil if Ruff
    /// couldn't, such as for a syntax error.
    @concurrent
    public static func tidy(_ text: String, file: URL, ruff: URL, environment: [String: String]) async -> String? {
        let name = ["--stdin-filename", file.plainPath, "-"]
        guard let sorted = filter(text, ruff, ["check", "--select", "I", "--fix-only", "--quiet", "--no-cache"] + name, environment)
        else { return nil }
        return filter(sorted, ruff, ["format", "--quiet", "--no-cache"] + name, environment)
    }

    private static func filter(_ input: String, _ program: URL, _ arguments: [String], _ environment: [String: String]) -> String? {
        let process = Process(), inward = Pipe(), outward = Pipe()
        process.executableURL = program
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = URL(filePath: arguments.dropLast().last ?? "/").deletingLastPathComponent()
        process.standardInput = inward
        process.standardOutput = outward
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        // Written from elsewhere, or a long file would fill both pipes and stop.
        let writer = inward.fileHandleForWriting
        DispatchQueue.global().async {
            try? writer.write(contentsOf: Data(input.utf8))
            try? writer.close()
        }
        let output = (try? outward.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        guard process.terminationStatus == 0, !output.isEmpty || input.isEmpty else { return nil }
        return String(data: output, encoding: .utf8)
    }
}
