import Foundation
import Synchronization

/// What a model can do with the open project. Reading runs by itself; anything
/// that changes something comes back as a proposal for the person to decide.
public struct ProjectTools: Sendable {
    public var root: URL
    /// The files worth looking at, relative to the folder.
    public var paths: @Sendable () async -> [String]
    /// The text of files with unsaved edits, by relative path.
    public var unsaved: @Sendable () async -> [String: String]
    /// The project check's findings, one per line.
    public var problems: (@Sendable (_ path: String?) async -> String)?
    /// What a file imports and what imports it.
    public var imports: (@Sendable (_ path: String) async -> String)?
    public var environment: @Sendable () async -> [String: String]
    /// Git and the check run code from the project.
    public var isTrusted: Bool
    /// Ask before secrets are read, for a model that isn't on this Mac.
    public var guardsSecrets = false
    public var commandTimeout: Duration = .seconds(120)
    /// Set when the folder is a copy of a server's: commands run there.
    public var server: RemoteProject?
    /// Exchanges changes with the server, before and after a command.
    public var exchange: (@Sendable () async -> Void)?

    public init(
        root: URL, isTrusted: Bool, paths: @escaping @Sendable () async -> [String],
        unsaved: @escaping @Sendable () async -> [String: String] = { [:] },
        environment: @escaping @Sendable () async -> [String: String] = { ProcessInfo.processInfo.environment }
    ) {
        self.root = root
        self.isTrusted = isTrusted
        self.paths = paths
        self.unsaved = unsaved
        self.environment = environment
    }

    public var specs: [ToolSpec] {
        var specs = [
            ToolSpec("list_files", "Lists the project's files. Give a folder or part of a name to narrow it.",
                     [("folder", "string", "Only files under this folder", false), ("name", "string", "Only paths containing this", false)]),
            ToolSpec("read_file", "Reads a file, or some of its lines.",
                     [("path", "string", "Relative to the project", true), ("from_line", "integer", "First line, from 1", false),
                      ("to_line", "integer", "Last line", false)]),
            ToolSpec("search", "Searches the text of every project file. Faster than grep.",
                     [("query", "string", "What to find", true), ("regex", "boolean", "The query is a regular expression", false),
                      ("folder", "string", "Only under this folder", false)]),
            ToolSpec("write_file", "Creates a file or replaces all of it. The person must approve.",
                     [("path", "string", "Relative to the project", true), ("content", "string", "The whole new content", true)]),
            ToolSpec("edit_file", "Replaces one exact piece of a file. The person must approve.",
                     [("path", "string", "Relative to the project", true), ("old_text", "string", "Text that occurs exactly once", true),
                      ("new_text", "string", "What to put there", true)]),
            ToolSpec("run_command", "Runs a shell command in the project folder, for tests, builds and scripts. The person must approve.",
                     [("command", "string", "A zsh command", true)]),
        ]
        if problems != nil {
            specs.append(ToolSpec("project_problems", "Type errors and lint findings from checking the project.",
                                  [("path", "string", "Only this file or folder", false)]))
        }
        if imports != nil {
            specs.append(ToolSpec("imports_of", "Which files a file imports, and which import it.",
                                  [("path", "string", "Relative to the project", true)]))
        }
        if isTrusted { specs.append(ToolSpec("git_changes", "What has changed since the last commit.", [("path", "string", "Only this file", false)])) }
        return specs
    }

    // MARK: Deciding

    public enum Change: Sendable, Equatable {
        case write(path: String, before: String?, after: String)
        case command(String)
        case readSecret(path: String)
    }

    public struct Proposal: Sendable, Equatable, Identifiable {
        public let id = UUID()
        public let call: ToolCall
        public let change: Change
        public var warning: String?
    }

    public enum Step: Sendable {
        case done(String)
        /// Nothing happens unless the person says yes and `perform` is called.
        case ask(Proposal)
    }

    /// Runs a call that only reads, or describes what one that doesn't would do.
    @concurrent
    public func step(_ call: ToolCall, limit: Int) async -> Step {
        do {
            let values = call.values
            func text(_ name: String) throws -> String {
                guard let value = values[name] as? String else { throw ChatFailure("Missing “\(name)”.") }
                return value
            }
            func optional(_ name: String) -> String? { (values[name] as? String).flatMap { $0.isEmpty ? nil : $0 } }

            switch call.name {
            case "list_files":
                return .done(Self.cut(await list(folder: optional("folder"), name: optional("name")), limit))
            case "read_file":
                let path = try text("path"), url = try ToolGuard.resolve(path, in: root)
                let from = Self.number(values["from_line"]), to = Self.number(values["to_line"])
                if guardsSecrets, ToolGuard.looksSecret(path) || ToolGuard.looksSecret(ToolGuard.followed(url)) {
                    return .ask(Proposal(call: call, change: .readSecret(path: relative(url)), warning: "This file looks like it holds secrets, and the model isn’t on this Mac."))
                }
                return .done(try await read(url, from: from, to: to, limit: limit))
            case "search":
                return .done(Self.cut(try await search(try text("query"), isRegex: values["regex"] as? Bool ?? false, folder: optional("folder")), limit))
            case "write_file":
                let url = try writable(try text("path"))
                let before = try await current(url)
                return .ask(proposal(call, url, before: before, after: try text("content")))
            case "edit_file":
                let url = try writable(try text("path")), old = try text("old_text"), new = try text("new_text")
                guard let before = try await current(url) else { throw ChatFailure("There's no such file. Use write_file to create it.") }
                let found = old.isEmpty ? 0 : before.components(separatedBy: old).count - 1
                guard found == 1 else { throw ChatFailure("old_text occurs \(found) times; it must occur exactly once.") }
                return .ask(proposal(call, url, before: before, after: before.replacingOccurrences(of: old, with: new, options: .literal)))
            case "run_command":
                let command = try text("command")
                guard !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ChatFailure("The command is empty.") }
                return .ask(Proposal(call: call, change: .command(command)))
            case "project_problems" where problems != nil:
                guard isTrusted else { throw ChatFailure("The folder isn’t trusted, so nothing in it is run.") }
                return .done(Self.cut(await problems!(optional("path")), limit))
            case "imports_of" where imports != nil:
                return .done(Self.cut(await imports!(try text("path")), limit))
            case "git_changes" where isTrusted:
                return .done(Self.cut(await changes(optional("path")), limit))
            default:
                throw ChatFailure("There's no tool called \(call.name).")
            }
        } catch {
            return .done("Error: \(error.localizedDescription)")
        }
    }

    /// Carries out what the person approved.
    @concurrent
    public func perform(_ proposal: Proposal, limit: Int) async -> String {
        do {
            switch proposal.change {
            case .command(let command):
                return await run(command, limit: limit)
            case .readSecret(let path):
                let values = proposal.call.values
                return try await read(try ToolGuard.resolve(path, in: root),
                                      from: Self.number(values["from_line"]), to: Self.number(values["to_line"]), limit: limit)
            case .write(let path, let before, let after):
                // Checked again: things may have changed while it waited.
                let url = try writable(path)
                guard try await current(url) == before else {
                    return "Error: the file changed since the person saw the difference. Read it again."
                }
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                // Writing to what a link points at keeps the link and the permissions.
                try Data(after.utf8).write(to: URL(filePath: ToolGuard.followed(url)))
                return "Written."
            }
        } catch {
            return "Error: \(error.localizedDescription)"
        }
    }

    // MARK: Reading

    private func relative(_ url: URL) -> String { String(url.plainPath.dropFirst(root.plainPath.count + 1)) }

    private func list(folder: String?, name: String?) async -> String {
        var found = await paths()
        if let folder, folder != "." {
            let prefix = folder.hasSuffix("/") ? folder : folder + "/"
            found = found.filter { $0.hasPrefix(prefix) }
        }
        if let name { found = found.filter { $0.localizedCaseInsensitiveContains(name) } }
        if found.isEmpty { return "No files." }
        let shown = found.sorted().prefix(500)
        return shown.joined(separator: "\n") + (found.count > shown.count ? "\n… \(found.count - shown.count) more. Narrow it down." : "")
    }

    private func read(_ url: URL, from: Int?, to: Int?, limit: Int) async throws -> String {
        let path = relative(url)
        let edited = await unsaved()[path]
        guard let text = try edited ?? Self.text(of: url) else { throw ChatFailure("There's no file at \(path).") }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let first = max(1, from ?? 1), last = min(lines.count, to ?? lines.count)
        guard first <= last else { throw ChatFailure("\(path) has \(lines.count) lines.") }
        var body = "", end = first - 1
        for line in lines[(first - 1)..<last] {
            if body.utf8.count + line.utf8.count > limit, end >= first { break }
            body += line + "\n"
            end += 1
        }
        let note = edited == nil ? "" : " (with unsaved edits)"
        let more = end < last ? "\n… cut here. Ask from line \(end + 1)." : ""
        return "\(path), lines \(first)–\(end) of \(lines.count)\(note):\n" + Self.cut(body, limit) + more
    }

    private static func text(of url: URL) throws -> String? {
        guard FileManager.default.fileExists(atPath: url.plainPath) else { return nil }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= TextSearch.largestFile else { throw ChatFailure("The file is too big to read.") }
        let data = try Data(contentsOf: url)
        guard !data.prefix(8000).contains(0), let text = String(data: data, encoding: .utf8) else { throw ChatFailure("It isn’t a text file.") }
        return text
    }

    private func search(_ query: String, isRegex: Bool, folder: String?) async throws -> String {
        let query = TextSearch.Query(text: query, isRegex: isRegex)
        guard query.isValid else { throw ChatFailure("That regular expression isn’t valid.") }
        var files = await paths()
        if let folder, folder != "." { files = files.filter { $0.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") } }
        // Only what's really inside the folder, and nothing secret for a model elsewhere.
        files = files.filter { path in
            guard let url = try? ToolGuard.resolve(path, in: root) else { return false }
            return !guardsSecrets || !ToolGuard.looksSecret(path) && !ToolGuard.looksSecret(ToolGuard.followed(url))
        }
        let results = await TextSearch.run(query, in: root, paths: files, openTexts: await unsaved(), limit: 100)
        if results.files.isEmpty { return "No results." }
        let lines = results.files.flatMap { file in file.matches.map { "\(file.path):\($0.line): \($0.preview)" } }
        return lines.joined(separator: "\n") + (results.isCut ? "\n… there are more. Narrow it down." : "")
    }

    private func changes(_ path: String?) async -> String {
        let environment = await environment()
        let git = URL(filePath: "/usr/bin/env")
        // No helpers from the repository's settings: this runs without asking.
        let safe = ["git", "-c", "core.fsmonitor=false", "--no-optional-locks", "--literal-pathspecs"]
        let names = await TextFilter.run("", through: git, safe + ["diff", "--name-only", "-z", "HEAD"], in: root, environment: environment) ?? ""
        let untracked = await TextFilter.run("", through: git, safe + ["ls-files", "--others", "--exclude-standard", "-z"], in: root, environment: environment) ?? ""
        var changed = names.split(separator: "\0").map(String.init)
        if let path { changed = changed.filter { $0 == path } }
        let readable = changed.filter { !guardsSecrets || !ToolGuard.looksSecret($0) }
        var result = ""
        if !readable.isEmpty {
            result = await TextFilter.run(
                "", through: git, safe + ["diff", "--no-ext-diff", "--no-textconv", "HEAD", "--"] + readable,
                in: root, environment: environment) ?? ""
        }
        let new = untracked.split(separator: "\0").map(String.init).filter { path == nil || $0 == path }
        if !new.isEmpty { result += "\nNew files:\n" + new.prefix(100).joined(separator: "\n") }
        return result.isEmpty ? "No changes." : result
    }

    // MARK: Changing

    private func writable(_ path: String) throws -> URL {
        let url = try ToolGuard.resolve(path, in: root)
        guard !ToolGuard.isInsideGit(relative(url)), !ToolGuard.isInsideGit(ToolGuard.followed(url)) else {
            throw ChatFailure("Nothing is written into .git.")
        }
        return url
    }

    /// What's in a file now; nil if it doesn't exist.
    private func current(_ url: URL) async throws -> String? {
        if await unsaved()[relative(url)] != nil { throw ChatFailure("The person has unsaved edits in that file. Ask them to save it first.") }
        return try Self.text(of: url)
    }

    private func proposal(_ call: ToolCall, _ url: URL, before: String?, after: String) -> Proposal {
        let path = relative(url)
        var warning = ToolGuard.warning(forWriting: path)
        let target = ToolGuard.followed(url), expected = ToolGuard.followed(root) + "/" + path
        if target.caseInsensitiveCompare(expected) != .orderedSame {
            warning = "This is a link. What changes is \(target)."
        }
        return Proposal(call: call, change: .write(path: path, before: before, after: after), warning: warning)
    }

    private func run(_ command: String, limit: Int) async -> String {
        // Nothing to type into: a command that waits for input ends instead.
        await exchange?()
        let script = server.map {
            Script(executable: "/usr/bin/ssh", arguments: $0.arguments(running: "exec </dev/null\n" + command), directory: root, title: "command")
        } ?? Script(executable: "/bin/zsh", arguments: ["-c", "exec </dev/null\n" + command], directory: root, title: "command")
        let output = Mutex(Data())
        let environment = await environment()
        let (ended, end) = AsyncStream.makeStream(of: Int32.self)
        let running: RunningScript
        do {
            running = try RunningScript(script, environment: environment) { data in
                output.withLock { all in
                    all.append(data)
                    // The start and the end say the most.
                    if all.count > 400_000 { all.removeSubrange(100_000..<(all.count - 100_000)) }
                }
            } onExit: { status in
                end.yield(status)
                end.finish()
            }
        } catch {
            return "Error: \(error.localizedDescription)"
        }
        let timedOut = Atomic(false)
        let timer = Task { [commandTimeout] in
            try await Task.sleep(for: commandTimeout)
            timedOut.store(true, ordering: .relaxed)
            running.stop()
        }
        let status = await withTaskCancellationHandler {
            // Waited for outside this task, so stopping still ends the program first.
            await Task.detached { await ended.first { _ in true } ?? -1 }.value
        } onCancel: {
            running.stop()
        }
        timer.cancel()
        await exchange?()
        var printed = OutputText(limit: 100_000)
        printed.append(output.withLock { $0 })
        let text = printed.text
        let how = timedOut.load(ordering: .relaxed) ? "Stopped after \(commandTimeout.components.seconds) seconds." : "Exit status \(status)."
        return how + "\n" + Self.cut(text, limit)
    }

    /// Keeps the start and the end of something too long.
    static func cut(_ text: String, _ limit: Int) -> String {
        guard text.utf8.count > limit else { return text }
        return String(decoding: text.utf8.prefix(limit * 2 / 3), as: UTF8.self) + "\n… cut …\n"
            + String(decoding: text.utf8.suffix(limit / 3), as: UTF8.self)
    }

    private static func number(_ value: Any?) -> Int? {
        (value as? NSNumber)?.intValue ?? (value as? String).flatMap(Int.init)
    }
}
