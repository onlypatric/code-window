import Foundation
import LanguageClient
import Observation
import Synchronization
import Workspace

/// Checks every file of a project with the command line checkers, so problems
/// in files that aren't open show too. It starts when first looked at, and
/// from then on follows changes.
@Observable
final class ProjectChecker {
    private(set) var problems: [CheckedProblem] = []
    private(set) var isChecking = false
    private(set) var hasChecked = false
    /// Checkers that couldn't run, and why.
    private(set) var notes: [String] = []

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var process: RunningScript?
    @ObservationIgnored private var project: (folder: URL, environment: Task<[String: String], Never>, paths: () async -> [String])?

    /// Checks now. A check that's running starts over.
    func check(folder: URL, environment: Task<[String: String], Never>, paths: @escaping () async -> [String]) {
        project = (folder, environment, paths)
        start(after: .zero)
    }

    /// Checks again after a pause, if it has been asked for before.
    func filesDidChange(_ changes: FolderChanges) {
        guard project != nil else { return }
        let matters = changes.files.keys.contains { path in
            // Build output and caches change all the time, also because of the checkers.
            !path.split(separator: "/").contains { $0 == "node_modules" || ($0.hasPrefix(".") && $0 != ".") }
                && ["ts", "tsx", "js", "jsx", "mjs", "cjs", "mts", "cts", "json", "py", "pyi", "toml"].contains((path as NSString).pathExtension)
        }
        if matters || !changes.needRescan.isEmpty { start(after: .milliseconds(1500)) }
    }

    func stop() {
        task?.cancel()
        process?.stop()
        project = nil
    }

    private func start(after delay: Duration) {
        guard let project else { return }
        task?.cancel()
        process?.stop()
        task = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.run(project.folder, environment: await project.environment.value, paths: await project.paths())
        }
    }

    private func run(_ folder: URL, environment: [String: String], paths: [String]) async {
        isChecking = true
        var found: [CheckedProblem] = [], notes: [String] = []
        let tools = LanguageTools(environment: environment)
        let own = paths.filter { !$0.split(separator: "/").contains("node_modules") }

        // A monorepo has one configuration per package.
        let configurations = own.filter { ($0 as NSString).lastPathComponent == "tsconfig.json" }.sorted().prefix(12)
        for configuration in configurations {
            let part = (configuration as NSString).deletingLastPathComponent
            let directory = part.isEmpty ? folder : folder.appending(path: part, directoryHint: .notDirectory)
            let arguments = ["-p", "tsconfig.json", "--noEmit", "--pretty", "false", "--incremental", "false"]
            // The project's own compiler agrees with its build.
            let script: Script
            if let compiler = Self.compiler(from: directory, project: folder) {
                script = Script(executable: "/usr/bin/env", arguments: ["node", compiler] + arguments, directory: directory, title: "tsc")
            } else if let command = tools.command(for: .typescript, project: folder) {
                script = Script(executable: command.executable.plainPath, arguments: arguments, directory: directory, title: "tsc")
            } else {
                notes.append(String(localized: "TypeScript isn’t installed. Open a TypeScript file to install it."))
                break
            }
            await collect(script, environment, .typescript, in: part, into: &found, notes: &notes)
            if Task.isCancelled { return }
        }

        if own.contains(where: { $0.hasSuffix(".py") }) {
            for (kind, checker, arguments) in [
                (ServerKind.ty, CheckedProblem.Checker.ty, ["check", "--output-format", "concise"]),
                (.ruff, .ruff, ["check", "--output-format", "concise", "--no-cache"]),
            ] {
                guard let command = tools.command(for: kind, project: folder) else {
                    notes.append(String(localized: "\(kind.displayName) isn’t installed. Open a Python file to install it."))
                    continue
                }
                let script = Script(executable: command.executable.plainPath, arguments: arguments, directory: folder, title: kind.rawValue)
                await collect(script, command.environment, checker, in: "", into: &found, notes: &notes)
                if Task.isCancelled { return }
            }
        }

        // Both Python checkers report an undefined name; once is enough.
        let undefined = Set(found.filter { $0.code == "unresolved-reference" }.map { "\($0.path):\($0.line):\($0.column)" })
        found.removeAll { $0.code == "F821" && undefined.contains("\($0.path):\($0.line):\($0.column)") }
        problems = Array(Set(found)).sorted { ($0.path, $0.line, $0.column) < ($1.path, $1.line, $1.column) }
        self.notes = notes
        isChecking = false
        hasChecked = true
    }

    private func collect(
        _ script: Script, _ environment: [String: String], _ checker: CheckedProblem.Checker, in part: String,
        into found: inout [CheckedProblem], notes: inout [String]
    ) async {
        var environment = environment
        environment["NO_COLOR"] = "1"
        let output = Mutex(OutputText(limit: 2_000_000))
        let status: Int32? = await withCheckedContinuation { continuation in
            do {
                process = try RunningScript(script, environment: environment) { data in
                    output.withLock { $0.append(data) }
                } onExit: { continuation.resume(returning: $0) }
            } catch {
                continuation.resume(returning: nil)
            }
        }
        process = nil
        guard !Task.isCancelled else { return }
        let text = output.withLock { $0.text }
        let problems = CheckedProblem.parse(text, from: checker, in: part)
        found += problems
        // It failed without pointing at a file, such as on a bad setting.
        if problems.isEmpty, status != 0 {
            let start = text.split(whereSeparator: \.isNewline).prefix(3).joined(separator: "\n")
            notes.append(start.isEmpty ? String(localized: "\(script.title) couldn’t run") : "\(script.title): \(start)")
        }
    }

    /// The TypeScript that the project installed, for this folder or one above.
    private static func compiler(from directory: URL, project: URL) -> String? {
        var folder = directory
        while true {
            let compiler = folder.appending(path: "node_modules/typescript/bin/tsc", directoryHint: .notDirectory)
            if FileManager.default.fileExists(atPath: compiler.plainPath) { return compiler.plainPath }
            guard folder.plainPath != project.plainPath, folder.isInside(project) else { return nil }
            folder = folder.deletingLastPathComponent()
        }
    }
}
