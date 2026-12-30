import Foundation

/// A repository on disk. These functions only read; the ones that change
/// something are in `Repository+Changes`.
public struct Repository: Sendable {
    public let root: URL
    /// Where Git keeps its data, usually `.git`.
    public let gitFolder: URL
    public let git: Git

    /// The tree of a repository without any files.
    static let emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

    /// Finds the repository that contains a folder.
    public static func find(at folder: URL, environment: [String: String]) async throws -> Repository? {
        let output = try await Git(folder: folder, environment: environment)
            .attempt(["rev-parse", "--show-toplevel", "--absolute-git-dir"])
        let lines = output.text.split(separator: "\n").map(String.init)
        guard output.isSuccess, lines.count == 2 else { return nil }
        let root = URL(filePath: lines[0], directoryHint: .notDirectory)
        return Repository(
            root: root, gitFolder: URL(filePath: lines[1], directoryHint: .notDirectory),
            git: Git(folder: root, environment: environment))
    }

    // MARK: Everything at once

    public func state(limit: Int = 500) async throws -> RepositoryState {
        async let statusOutput = git.run("status", "--porcelain=v2", "--branch", "-z", "--untracked-files=all", "--no-renames")
        async let branchList = branches()
        async let remoteList = remotes()
        async let stashes = git.attempt(["stash", "list", "--format=%gs"])

        var state = RepositoryState()
        parseStatus(try await statusOutput.data, into: &state)
        state.branches = try await branchList
        state.remotes = try await remoteList
        try await findMatchingBranch(&state)
        state.operation = operation()
        if state.operation != nil { state.incomingName = try await incomingName() }
        if let branch = state.branch {
            state.hasSetAside = try await stashes.text.split(separator: "\n").contains { $0.hasSuffix(Self.setAsideMark(branch)) }
        }
        if state.head != nil {
            async let counts = lineCounts(against: "HEAD")
            async let history = commits(limit: limit)
            let hasRemotes = !state.remotes.isEmpty
            async let onlyHere = commitsOnlyHere(hasRemotes: hasRemotes)
            let found = try await counts, local = try await onlyHere
            for index in state.changes.indices {
                if let count = found[state.changes[index].path] { (state.changes[index].added, state.changes[index].removed) = count }
            }
            let labels = Self.labels(state)
            var commits = try await history
            state.hasMore = commits.count > limit
            commits = Array(commits.prefix(limit))
            state.commits = commits.map { commit in
                var commit = commit
                commit.labels = labels[commit.id] ?? []
                commit.isOnlyHere = local.contains(commit.id)
                return commit
            }
        }
        for index in state.changes.indices where state.changes[index].kind == .new && state.changes[index].added == 0 {
            state.changes[index].added = Self.lineCount(of: root.appending(path: state.changes[index].path))
        }
        return state
    }

    /// A branch can be on the server without being connected to it, if it was
    /// pushed from the terminal. The same name is taken to mean the same branch.
    private func findMatchingBranch(_ state: inout RepositoryState) async throws {
        guard state.upstream == nil, let name = state.branch, state.head != nil,
              let online = state.branches.first(where: { $0.isRemote && $0.name == name }) else { return }
        let upstream = "\(online.remote ?? "")/\(online.name)"
        let counts = try await git.run("rev-list", "--left-right", "--count", "HEAD...refs/remotes/\(upstream)").line
            .split(separator: "\t").compactMap { Int($0) }
        guard counts.count == 2 else { return }
        state.upstream = upstream
        (state.ahead, state.behind) = (counts[0], counts[1])
    }

    private func parseStatus(_ data: Data, into state: inout RepositoryState) {
        for field in data.split(separator: 0) {
            let text = String(decoding: field, as: UTF8.self)
            if text.hasPrefix("# ") {
                let words = text.split(separator: " ").map(String.init)
                switch words[1] {
                case "branch.oid": state.head = words[2] == "(initial)" ? nil : words[2]
                case "branch.head": state.branch = words[2] == "(detached)" ? nil : words[2]
                case "branch.upstream": state.upstream = words[2]
                case "branch.ab":
                    state.ahead = Int(words[2].dropFirst()) ?? 0
                    state.behind = Int(words[3].dropFirst()) ?? 0
                default: break
                }
                continue
            }
            // "1 XY sub mH mI mW hH hI path", "u XY sub m1 m2 m3 mW h1 h2 h3 path" or "? path".
            let pathIndex = text.hasPrefix("1 ") ? 8 : text.hasPrefix("u ") ? 10 : 1
            let words = text.split(separator: " ", maxSplits: pathIndex, omittingEmptySubsequences: false).map(String.init)
            guard words.count == pathIndex + 1 else { continue }
            let path = words[pathIndex]
            switch words[0] {
            case "?": state.changes.append(FileChange(path: path, kind: .new))
            case "u": state.changes.append(FileChange(path: path, kind: .conflicted))
            case "1":
                let marks = Array(words[1])
                let kind: FileChange.Kind = marks[1] == "D" || (marks[0] == "D" && marks[1] == ".") ? .deleted
                    : marks[0] == "A" ? .new : .edited
                // Added and then deleted again: nothing is left to commit.
                if marks == ["A", "D"] { continue }
                if let index = state.changes.firstIndex(where: { $0.path == path }) { state.changes.remove(at: index) }
                state.changes.append(FileChange(path: path, kind: kind, isStaged: marks[0] != "."))
            default: break
            }
        }
        // A file that was staged as deleted but still exists is listed twice.
        var seen: [String: Int] = [:], unique: [FileChange] = []
        for change in state.changes {
            if let index = seen[change.path] { unique[index].kind = .edited } else {
                seen[change.path] = unique.count
                unique.append(change)
            }
        }
        state.changes = unique.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    private static func lineCount(of url: URL) -> Int {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 2_000_000,
              let data = try? Data(contentsOf: url), !data.contains(0) else { return 0 }
        return data.count { $0 == 10 } + (data.last == nil || data.last == 10 ? 0 : 1)
    }

    // MARK: History

    private func commits(limit: Int) async throws -> [CommitItem] {
        // One more than asked, to know whether there's more.
        try await log(["--topo-order", "--max-count=\(limit + 1)", "HEAD", "--branches", "--remotes"])
    }

    func log(_ arguments: [String]) async throws -> [CommitItem] {
        let output = try await git.run(["log", "-z", "--format=%H%x1f%P%x1f%an%x1f%at%x1f%s%x1f%b"] + arguments + ["--"])
        return output.data.split(separator: 0).compactMap { record in
            let fields = String(decoding: record, as: UTF8.self)
                .split(separator: "\u{1f}", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 6 else { return nil }
            return CommitItem(
                id: fields[0], parents: fields[1].split(separator: " ").map(String.init), title: fields[4],
                details: fields[5].trimmingCharacters(in: .whitespacesAndNewlines), author: fields[2],
                date: Date(timeIntervalSince1970: Double(fields[3]) ?? 0))
        }
    }

    private func commitsOnlyHere(hasRemotes: Bool) async throws -> Set<String> {
        guard hasRemotes else { return [] }
        let output = try await git.run("rev-list", "--max-count=2000", "HEAD", "--branches", "--not", "--remotes")
        return Set(output.text.split(separator: "\n").map(String.init))
    }

    private func branches() async throws -> [Branch] {
        let output = try await git.run(
            "for-each-ref", "--format=%(refname)%00%(objectname)%00%(upstream:short)%00%(symref)", "refs/heads", "refs/remotes")
        return output.text.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
            // `origin/HEAD` only points at another branch.
            guard fields.count == 4, fields[3].isEmpty else { return nil }
            if fields[0].hasPrefix("refs/heads/") {
                return Branch(name: String(fields[0].dropFirst(11)), commit: fields[1],
                              upstream: fields[2].isEmpty ? nil : fields[2])
            }
            let parts = fields[0].dropFirst(13).split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            return Branch(name: parts[1], commit: fields[1], remote: parts[0])
        }
    }

    /// A branch that's in the same place here and on the server gets one label.
    private static func labels(_ state: RepositoryState) -> [String: [BranchLabel]] {
        var labels: [String: [BranchLabel]] = [:]
        var joined: Set<String> = []
        for branch in state.branches where !branch.isRemote {
            let online = state.branches.first { other in
                guard let remote = other.remote else { return false }
                return branch.upstream.map { $0 == "\(remote)/\(other.name)" } ?? (other.name == branch.name)
            }
            let isSame = online?.commit == branch.commit
            if isSame, let online { joined.insert(online.id) }
            labels[branch.commit, default: []].append(
                BranchLabel(name: branch.name, place: isSame ? .both : .here, isCurrent: branch.name == state.branch))
        }
        for branch in state.branches where branch.isRemote && !joined.contains(branch.id) {
            labels[branch.commit, default: []].append(BranchLabel(name: branch.name, place: .online, remote: branch.remote))
        }
        return labels.mapValues { $0.sorted { ($0.isCurrent ? 0 : 1, $0.name) < ($1.isCurrent ? 0 : 1, $1.name) } }
    }

    private func remotes() async throws -> [Remote] {
        let output = try await git.attempt(["config", "-z", "--get-regexp", #"^remote\..*\.url$"#])
        return output.data.split(separator: 0).compactMap { entry in
            let parts = String(decoding: entry, as: UTF8.self).split(separator: "\n", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            return Remote(name: String(parts[0].dropFirst(7).dropLast(4)), address: parts[1])
        }
    }

    // MARK: Unfinished business

    func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: gitFolder.appending(path: name).path(percentEncoded: false))
    }

    private func operation() -> RepositoryState.Operation? {
        if exists("rebase-merge") || exists("rebase-apply") { return .rebase }
        if exists("MERGE_HEAD") { return .merge }
        if exists("REVERT_HEAD") { return .takeBack }
        if exists("CHERRY_PICK_HEAD") { return .copy }
        return nil
    }

    private func incomingName() async throws -> String? {
        for name in ["MERGE_HEAD", "REVERT_HEAD", "CHERRY_PICK_HEAD"] where exists(name) {
            let output = try await git.attempt(["name-rev", "--name-only", "--no-undefined", "--refs=refs/heads/*", "--refs=refs/remotes/*", name])
            // "feature" is the branch itself; "feature~2" only leads there.
            let found = output.line.replacingOccurrences(of: "remotes/", with: "")
            if output.isSuccess, !found.contains("~"), !found.contains("^") { return found }
        }
        return nil
    }

    // MARK: Files and diffs

    /// All files in a folder that `.gitignore` doesn't leave out, relative to
    /// that folder.
    /// A file as it was last committed, to compare the current one with. Empty
    /// for a new file, and nil if there's nothing to compare with.
    public func committedText(of url: URL, at commit: String = "HEAD") async throws -> String? {
        let prefix = root.path(percentEncoded: false)
        let full = url.path(percentEncoded: false)
        let start = prefix.hasSuffix("/") ? prefix : prefix + "/"
        guard full.hasPrefix(start), try await git.attempt(["rev-parse", "--verify", "-q", commit + "^{commit}"]).isSuccess else { return nil }
        let path = String(full.dropFirst(start.count))
        let shown = try await git.attempt(["show", commit + ":" + path])
        if shown.isSuccess { return shown.text }
        // Ignored files are never committed, so they aren't marked as new.
        let ignored = try await git.attempt(["check-ignore", "-q", "--", path], extra: ["GIT_LITERAL_PATHSPECS": "0"])
        return ignored.status == 1 ? "" : nil
    }

    public func fileNames(in folder: URL) async throws -> [String] {
        let output = try await Git(folder: folder, environment: git.environment)
            .run("ls-files", "-z", "--cached", "--others", "--exclude-standard", "--deduplicate")
        return output.data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
    }

    private func lineCounts(against version: String, _ other: String? = nil) async throws -> [String: (Int, Int)] {
        let output = try await git.run(
            ["diff", "--numstat", "-z", "--no-renames", "--no-ext-diff", version] + (other.map { [$0] } ?? []) + ["--"])
        var counts: [String: (Int, Int)] = [:]
        for record in output.data.split(separator: 0) {
            let fields = String(decoding: record, as: UTF8.self).split(separator: "\t", maxSplits: 2).map(String.init)
            if fields.count == 3 { counts[fields[2]] = (Int(fields[0]) ?? 0, Int(fields[1]) ?? 0) }
        }
        return counts
    }

    /// What differs from a commit, whether committed since or not. New files
    /// that git hasn't been told about are left out.
    public func changes(since commit: String) async throws -> [FileChange] {
        async let counts = lineCounts(against: commit)
        let names = try await git.run("diff", "--name-status", "-z", "--no-renames", "--no-ext-diff", commit, "--")
        let fields = names.data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        let found = try await counts
        return stride(from: 0, to: fields.count - 1, by: 2).map { index in
            let path = fields[index + 1]
            let kind: FileChange.Kind = switch fields[index] { case "A": .new; case "D": .deleted; default: .edited }
            return FileChange(path: path, kind: kind, added: found[path]?.0 ?? 0, removed: found[path]?.1 ?? 0)
        }
    }

    /// The files a commit changed. A merge is compared with the branch it went into.
    public func files(in commit: CommitItem) async throws -> [FileChange] {
        let parent = commit.parents.first ?? Self.emptyTree
        async let counts = lineCounts(against: parent, commit.id)
        let names = try await git.run("diff", "--name-status", "-z", "--no-renames", "--no-ext-diff", parent, commit.id, "--")
        let fields = names.data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        let found = try await counts
        return stride(from: 0, to: fields.count - 1, by: 2).map { index in
            let path = fields[index + 1]
            let kind: FileChange.Kind = switch fields[index] { case "A": .new; case "D": .deleted; default: .edited }
            return FileChange(path: path, kind: kind, added: found[path]?.0 ?? 0, removed: found[path]?.1 ?? 0)
        }
    }

    public func diff(of file: FileChange, in commit: CommitItem) async throws -> FileDiff {
        try await diff([commit.parents.first ?? Self.emptyTree, commit.id], path: file.path)
    }

    /// The uncommitted changes in a file, staged or not.
    public func diff(of file: FileChange) async throws -> FileDiff {
        let hasHead = try await git.attempt(["rev-parse", "--verify", "-q", "HEAD"]).isSuccess
        let isTracked = try await git.attempt(["ls-files", "--error-unmatch", "--", file.path]).isSuccess
        if isTracked { return try await diff([hasHead ? "HEAD" : Self.emptyTree], path: file.path) }
        // Git reports a difference with status 1 here, which isn't an error.
        let output = try await git.attempt(["diff", "--no-index", "--no-color", "--no-ext-diff", "--", "/dev/null", file.path])
        return FileDiff(output.data)
    }

    private func diff(_ versions: [String], path: String) async throws -> FileDiff {
        FileDiff(try await git.run(
            ["diff", "--no-color", "--no-ext-diff", "--no-textconv", "--no-renames"] + versions + ["--", path]).data)
    }

    // MARK: Looking ahead

    public struct MergePreview: Equatable, Sendable {
        public var commits: [CommitItem]
        public var conflicts: [String]
    }

    /// What merging would do, without doing it.
    public func previewMerge(of source: String, into target: String) async throws -> MergePreview {
        async let commits = log(["--max-count=200", "\(target)..\(source)"])
        let result = try await git.attempt(["merge-tree", "--write-tree", "--name-only", "-z", "--no-messages", target, source])
        guard result.status <= 1 else { throw GitFailure(result) }
        let names = result.data.split(separator: 0).dropFirst().map { String(decoding: $0, as: UTF8.self) }
        return MergePreview(commits: try await commits, conflicts: result.status == 1 ? names : [])
    }

    static func setAsideMark(_ branch: String) -> String { "Set aside on \(branch) by Code Window" }
}
