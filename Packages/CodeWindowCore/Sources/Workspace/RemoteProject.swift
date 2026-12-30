import Foundation
import Synchronization

/// A folder on another computer, worked on through a copy on this one.
/// Nothing is installed or left running there: every exchange is a plain `ssh`
/// command with `sh`, `find`, `cksum`, `tar` and `cat`.
public struct RemoteProject: Sendable, Equatable, Codable {
    /// As `ssh` takes it: `host`, `user@host` or a name from `~/.ssh/config`.
    public var host: String
    /// The folder there, absolute or starting with `~/`.
    public var path: String

    public init(host: String, path: String) throws {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        var path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        // A name starting with a dash would be taken as an option.
        guard !host.isEmpty, !host.hasPrefix("-"), !host.contains(where: \.isWhitespace) else {
            throw RemoteFailure("Enter a host, such as me@server.")
        }
        guard path.hasPrefix("/") || path.hasPrefix("~/"), path != "/", path != "~", !path.contains("\n") else {
            throw RemoteFailure("Enter a folder on the server, such as ~/project or /srv/app.")
        }
        self.host = host
        self.path = path
    }

    public var name: String { (path as NSString).lastPathComponent }

    /// The folder as the remote shell reads it.
    public var quotedPath: String {
        path.hasPrefix("~/") ? "\"$HOME\"/" + ShellCommand.quote(String(path.dropFirst(2))) : ShellCommand.quote(path)
    }

    // MARK: The copy

    /// Where copies are kept.
    public static var copies: URL {
        URL.applicationSupportDirectory.appending(path: "CodeWindow/remote", directoryHint: .isDirectory)
    }

    /// The copy of this folder. Its state is kept beside it, not inside.
    public func mirror(in copies: URL = RemoteProject.copies) -> URL {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in "\(host)\n\(path)".utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        let safe = String(host.map { $0.isLetter || $0.isNumber || "@.-_".contains($0) ? $0 : "-" })
        return copies.appending(path: "\(safe)-\(String(hash, radix: 16))/\(name)", directoryHint: .isDirectory)
    }

    /// The remote folder a local one is a copy of, if it is one.
    public static func of(_ folder: URL, in copies: URL = RemoteProject.copies) -> RemoteProject? {
        guard folder.plainPath.hasPrefix(copies.plainPath + "/"),
              let data = try? Data(contentsOf: stateFile(for: folder)),
              let state = try? JSONDecoder().decode(RemoteSync.State.self, from: data) else { return nil }
        return state.project
    }

    static func stateFile(for mirror: URL) -> URL {
        mirror.deletingLastPathComponent().appending(path: "remote.json", directoryHint: .notDirectory)
    }

    // MARK: Connecting

    /// Connections are shared for a minute of quiet, so saving is quick, and
    /// then closed. Passwords are never asked for: use a key or the agent.
    public static var options: [String] {
        let sockets = "/tmp/code-window-ssh-\(getuid())"
        try? FileManager.default.createDirectory(atPath: sockets, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return ["-o", "BatchMode=yes", "-o", "ConnectTimeout=15", "-o", "ControlMaster=auto",
                "-o", "ControlPath=\(sockets)/%C", "-o", "ControlPersist=60"]
    }

    /// What to type to get a shell in the folder.
    public var terminalCommand: String {
        "ssh -t \(ShellCommand.quote(host)) " + ShellCommand.quote("cd \(quotedPath) && exec \"$SHELL\" -l")
    }

    /// The argument list that runs a command in the folder.
    public func arguments(running command: String) -> [String] {
        // Through `sh`, whatever the login shell is.
        Self.options + [host, "sh -c " + ShellCommand.quote("cd \(quotedPath) || exit 66\n" + command)]
    }
}

public struct RemoteFailure: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Carries changes between a remote folder and its copy. What both had at the
/// last exchange is remembered, so a change on either side is told apart from a
/// change on both, which is never overwritten.
public actor RemoteSync {
    public struct State: Codable, Sendable {
        public var project: RemoteProject
        /// Each file's checksum and size, as both sides last had it.
        var files: [String: String] = [:]
    }

    public struct Report: Sendable, Equatable {
        public var downloaded: [String] = []
        public var uploaded: [String] = []
        /// Changed on both sides. Left alone on both.
        public var conflicts: [String] = []
        /// Deleted there, so moved to the Trash here.
        public var removedHere: [String] = []
        /// Deleted here. Deleted there only when you say so.
        public var toDelete: [String] = []
    }

    /// Folders and files that are rebuilt, huge or not yours to edit.
    static let skipped = [".git", "node_modules", ".next", ".venv", "venv", "__pycache__", "target", ".turbo",
                          "coverage", ".mypy_cache", ".ruff_cache", ".pytest_cache", ".DS_Store", "*.cwtmp"]
    /// In blocks of 512 bytes: 5 MB.
    static let largest = 10_000
    static let mostFiles = 20_000

    public let project: RemoteProject
    public let mirror: URL
    private let ssh: URL

    /// The `ssh` to use. Tests put a stand-in here.
    public nonisolated(unsafe) static var program = URL(filePath: "/usr/bin/ssh")

    public init(project: RemoteProject, mirror: URL, ssh: URL = RemoteSync.program) {
        self.project = project
        self.mirror = mirror
        self.ssh = ssh
    }

    private var stateFile: URL { RemoteProject.stateFile(for: mirror) }

    private func load() -> State {
        (try? JSONDecoder().decode(State.self, from: Data(contentsOf: stateFile))) ?? State(project: project)
    }

    private func store(_ state: State) throws {
        try FileManager.default.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: stateFile, options: .atomic)
    }

    // MARK: Listing

    /// Lists files with their checksums: the same command on both sides.
    static func listing(_ only: [String]?) -> String {
        if let only {
            let names = only.map { ShellCommand.quote("./" + $0) }.joined(separator: " ")
            return "for f in \(names); do if [ -f \"$f\" ] && [ ! -L \"$f\" ]; then cksum \"$f\"; fi; done"
        }
        let pruned = skipped.map { "-name " + ShellCommand.quote($0) }.joined(separator: " -o ")
        // Names with line breaks can't be listed, so they're left alone.
        return "find . \\( \(pruned) \\) -prune -o -type f -size -\(largest) ! -name '*\n*' -exec cksum {} +"
    }

    static func parse(_ listing: String) -> [String: String] {
        var files: [String: String] = [:]
        for line in listing.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2)
            guard parts.count == 3, parts[2].hasPrefix("./") else { continue }
            let path = String(parts[2].dropFirst(2))
            // Nothing a server says may lead outside the copy.
            guard !path.isEmpty, !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { continue }
            files[path] = "\(parts[0]) \(parts[1])"
        }
        return files
    }

    static func isSkipped(_ path: String) -> Bool {
        path.split(separator: "/").contains { part in
            skipped.contains(String(part)) || part.hasSuffix(".cwtmp")
        }
    }

    // MARK: Exchanging

    /// Brings the two sides together.
    ///
    /// - Parameters:
    ///   - only: Look at these paths alone, such as a file just saved.
    ///   - deleting: Paths deleted here that may now be deleted there.
    ///   - keepingMine: Conflicts to settle with this copy.
    ///   - takingTheirs: Conflicts to settle with the server's.
    public func sync(
        only: [String]? = nil, deleting: Set<String> = [], keepingMine: Set<String> = [], takingTheirs: Set<String> = []
    ) throws -> Report {
        let only = only?.filter { !Self.isSkipped($0) }
        if only?.isEmpty == true { return Report() }
        var state = load()
        let isFirst = !FileManager.default.fileExists(atPath: mirror.plainPath)
        // A copy that vanished is fetched again; it isn't a thousand deletions.
        if isFirst { state = State(project: project) }
        try FileManager.default.createDirectory(at: mirror, withIntermediateDirectories: true)

        let there = Self.parse(try remote(Self.listing(only)))
        guard there.count <= Self.mostFiles else {
            throw RemoteFailure("That folder has more than \(Self.mostFiles) files. Open a folder inside it.")
        }
        let here = Self.parse(try local(Self.listing(only)))

        var report = Report(), wanted: [String] = []
        for path in Set(there.keys).union(here.keys).union(only ?? Array(state.files.keys)).sorted() {
            let base = state.files[path], mine = here[path], theirs = there[path]
            if mine == theirs {
                state.files[path] = mine
            } else if mine == base || takingTheirs.contains(path) {
                if theirs == nil {
                    // Gone there. It's kept in the Trash in case that was a mistake.
                    try? FileManager.default.trashItem(at: mirror.appending(path: path), resultingItemURL: nil)
                    state.files[path] = nil
                    report.removedHere.append(path)
                } else {
                    if mine != nil, takingTheirs.contains(path) {
                        try? FileManager.default.trashItem(at: mirror.appending(path: path), resultingItemURL: nil)
                    }
                    wanted.append(path)
                    state.files[path] = theirs
                }
            } else if theirs == base || keepingMine.contains(path) {
                if mine == nil {
                    if deleting.contains(path) {
                        _ = try remote("rm -f -- " + ShellCommand.quote("./" + path))
                        state.files[path] = nil
                    } else {
                        report.toDelete.append(path)
                    }
                } else {
                    try upload(path)
                    report.uploaded.append(path)
                    state.files[path] = mine
                }
            } else {
                report.conflicts.append(path)
            }
        }
        // A file saved here while its newer copy was on the way keeps the save,
        // and counts as changed on both sides next time.
        for path in try download(wanted, unless: here) {
            state.files[path] = load().files[path]
            report.conflicts.append(path)
            wanted.removeAll { $0 == path }
        }
        report.downloaded = wanted
        try store(state)
        return report
    }

    /// Written beside first, so a lost connection leaves the file whole, then
    /// into the file itself, which keeps its owner and permissions.
    private func upload(_ path: String) throws {
        let target = ShellCommand.quote("./" + path), folder = ShellCommand.quote("./" + (path as NSString).deletingLastPathComponent)
        let temporary = ShellCommand.quote("./" + path + ".cwtmp")
        let executable = FileManager.default.isExecutableFile(atPath: mirror.appending(path: path).plainPath)
        let data = try Data(contentsOf: mirror.appending(path: path))
        // The length is checked, as a cut connection ends the input early.
        _ = try remote("""
            mkdir -p -- \(folder) && cat > \(temporary) && [ "$(wc -c < \(temporary))" -eq \(data.count) ] &&
            { [ -e \(target) ] || new=1; } && cat \(temporary) > \(target) && rm -f -- \(temporary) &&
            { [ -z "$new" ] || [ \(executable ? 1 : 0) = 0 ] || chmod +x \(target); }
            """, input: data)
    }

    /// Returns the paths that were changed here meanwhile, and left alone.
    private func download(_ paths: [String], unless seen: [String: String]) throws -> [String] {
        guard !paths.isEmpty else { return [] }
        let list = Data(paths.map { "./" + $0 + "\n" }.joined().utf8)
        let archive = try run(ssh, project.arguments(running: "tar -cf - -T -"), input: list)
        // Unpacked aside, and only what was asked for is taken from it.
        let aside = FileManager.default.temporaryDirectory.appending(path: "code-window-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: aside) }
        _ = try run(URL(filePath: "/usr/bin/tar"), ["-xf", "-", "-C", aside.plainPath], input: archive)
        let now = Self.parse(try local(Self.listing(paths)))
        var changed: [String] = []
        for path in paths {
            // Taking theirs has already moved this one away.
            if now[path] != nil, now[path] != seen[path] {
                changed.append(path)
                continue
            }
            let source = aside.appending(path: path), target = mirror.appending(path: path)
            let kind = try? FileManager.default.attributesOfItem(atPath: source.plainPath)[.type] as? FileAttributeType
            guard kind == .typeRegular else { continue }
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: target.plainPath) {
                // Into the same file, so what's watching it sees a change.
                try Data(contentsOf: source).write(to: target)
            } else {
                try FileManager.default.copyItem(at: source, to: target)
            }
        }
        return changed
    }

    // MARK: Running

    private func remote(_ command: String, input: Data = Data()) throws -> String {
        String(decoding: try run(ssh, project.arguments(running: command), input: input), as: UTF8.self)
    }

    private func local(_ command: String) throws -> String {
        String(decoding: try run(URL(filePath: "/bin/sh"), ["-c", command], input: Data(), in: mirror), as: UTF8.self)
    }

    private func run(_ program: URL, _ arguments: [String], input: Data, in directory: URL? = nil) throws -> Data {
        let process = Process(), inward = Pipe(), outward = Pipe(), errors = Pipe()
        process.executableURL = program
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardInput = inward
        process.standardOutput = outward
        process.standardError = errors
        try process.run()
        let writer = inward.fileHandleForWriting
        // A command that ends early mustn't take the app with it.
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        DispatchQueue.global().async {
            try? writer.write(contentsOf: input)
            try? writer.close()
        }
        // Read aside, or a talkative command would fill the pipe and stop.
        let complaint = Mutex(Data()), heard = DispatchSemaphore(value: 0)
        let reader = errors.fileHandleForReading
        DispatchQueue.global().async {
            let data = (try? reader.read(upToCount: 4000)) ?? Data()
            complaint.withLock { $0 = data }
            heard.signal()
        }
        let output = (try? outward.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        // A shared connection keeps this open after the command has ended.
        _ = heard.wait(timeout: .now() + 0.5)
        guard process.terminationStatus == 0 else {
            let said = String(decoding: complaint.withLock { $0 }, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if process.terminationStatus == 66 { throw RemoteFailure("There's no folder \(project.path) on \(project.host).") }
            if said.contains("Permission denied") || said.contains("Host key verification failed") {
                throw RemoteFailure("\(said)\n\nConnect once in a terminal (ssh \(project.host)). Code Window uses keys and the SSH agent, never passwords.")
            }
            throw RemoteFailure(said.isEmpty ? "\(program.lastPathComponent) ended with \(process.terminationStatus)." : said)
        }
        return output
    }
}
