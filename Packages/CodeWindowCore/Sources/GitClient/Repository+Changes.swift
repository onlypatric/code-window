import Foundation

/// The actions. Each one can be undone, except pushing.
extension Repository {
    // MARK: Committing

    /// What goes into a commit.
    public struct Selection: Equatable, Sendable {
        public var files: [FileChange]
        /// Chunks to leave out, by path and `FileDiff.Chunk.key`.
        public var excludedChunks: [String: Set<String>]

        public init(files: [FileChange], excludedChunks: [String: Set<String>] = [:]) {
            self.files = files
            self.excludedChunks = excludedChunks
        }
    }

    /// Commits exactly what's selected. If it fails, what was staged before is
    /// staged again.
    public func commit(_ selection: Selection, message: String) async throws {
        try await undoable("Commit", keepsFiles: true, message: message) {
            let index = gitFolder.appending(path: "index")
            let backup = try? Data(contentsOf: index)
            do {
                // Read the changes first: they're relative to the last commit.
                var patches: [Data] = [], whole: [Data] = []
                for file in selection.files {
                    if let excluded = selection.excludedChunks[file.path], !excluded.isEmpty {
                        let diff = try await diff(of: file)
                        if diff.chunks.contains(where: { excluded.contains($0.key) }) {
                            if !diff.chunks.allSatisfy({ excluded.contains($0.key) }) { patches.append(diff.patch(excluding: excluded)) }
                            continue
                        }
                    }
                    whole.append(Data(file.path.utf8))
                }
                let hasHead = try await git.attempt(["rev-parse", "--verify", "-q", "HEAD"]).isSuccess
                try await git.run(hasHead ? ["reset", "-q"] : ["read-tree", "--empty"])
                if !whole.isEmpty {
                    try await git.run(["add", "-A", "--pathspec-from-file=-", "--pathspec-file-nul"],
                                      input: Data(whole.joined(separator: [0])))
                }
                for patch in patches {
                    try await git.run(["apply", "--cached", "--recount", "--whitespace=nowarn", "-"], input: patch)
                }
                let result = try await git.attempt(["commit", "-F", "-"], input: Data(message.utf8))
                guard result.isSuccess else {
                    let failure = GitFailure(result)
                    let hasHook = failure.reason == .other && exists("hooks/pre-commit")
                    throw hasHook ? GitFailure(.hookRefused, details: failure.details) : failure
                }
            } catch {
                if let backup { try? backup.write(to: index) }
                throw error
            }
        }
    }

    /// Puts files back to how they were in the last commit.
    public func discard(_ files: [FileChange]) async throws {
        try await undoable("Discard Changes") {
            let known = files.filter { $0.kind != .new }
            if !known.isEmpty {
                try await git.run(["restore", "--source=HEAD", "--staged", "--worktree", "--"] + known.map(\.path))
            }
            for file in files where file.kind == .new {
                _ = try await git.attempt(["rm", "-q", "--cached", "--", file.path])
                let url = root.appending(path: file.path)
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                // Undo has a copy of all but the largest files.
                if size > Self.largestNewFile {
                    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                } else {
                    try FileManager.default.removeItem(at: url)
                }
            }
        }
    }

    // MARK: Branches

    /// Starts a branch and goes to it. Uncommitted changes come along.
    public func createBranch(_ name: String, at commit: String? = nil) async throws {
        try await checkName(name)
        try await undoable("New Branch") {
            try await git.run(["switch", "-q", "--no-track", "-c", name] + (commit.map { [$0] } ?? []))
        }
    }

    private func checkName(_ name: String) async throws {
        guard !name.hasPrefix("-"), try await git.attempt(["check-ref-format", "--branch", name]).isSuccess
        else { throw GitFailure(.invalidName) }
    }

    public func switchTo(_ branch: Branch) async throws {
        try await undoable("Switch") { try await goTo(branch) }
    }

    private func goTo(_ branch: Branch) async throws {
        if let remote = branch.remote {
            try await git.run("switch", "-q", "-c", branch.name, "--track", "\(remote)/\(branch.name)")
        } else {
            try await git.run("switch", "-q", branch.name)
        }
    }

    /// Puts uncommitted changes away on this branch, then switches.
    public func setAsideAndSwitch(to branch: Branch, from current: String) async throws {
        // `stash` uses patterns of its own, which literal paths would break.
        try await git.run(["stash", "push", "-q", "--include-untracked", "-m", Self.setAsideMark(current)],
                          extra: ["GIT_LITERAL_PATHSPECS": "0"])
        do { try await goTo(branch) } catch {
            try await git.run("stash", "pop", "-q", "--index")
            throw error
        }
    }

    /// Brings back what was set aside on this branch.
    public func bringBack(on branch: String) async throws {
        let list = try await git.run("stash", "list", "--format=%gd%x1f%gs").text.split(separator: "\n")
        guard let entry = list.first(where: { $0.hasSuffix(Self.setAsideMark(branch)) }),
              let name = entry.split(separator: "\u{1f}").first else { return }
        try await git.run("stash", "pop", "-q", String(name))
    }

    public func deleteBranch(_ name: String) async throws {
        try await undoable("Delete Branch") { try await git.run("branch", "-q", "-D", "--", name) }
    }

    /// Moves a commit and all newer ones off this branch, onto a new one.
    public func moveCommits(from first: CommitItem, on current: String, to name: String) async throws {
        try await checkName(name)
        guard let parent = first.parents.first else { throw GitFailure(.other) }
        try await undoable("Move Commits") {
            try await git.run("switch", "-q", "--no-track", "-c", name)
            try await git.run("update-ref", "refs/heads/\(current)", parent)
        }
    }

    // MARK: Merging

    /// Merges one branch into another and stays on the second. Returns false
    /// if there are conflicts to decide.
    @discardableResult
    public func merge(_ source: Branch, into target: Branch, isCurrent: Bool) async throws -> Bool {
        try await undoable("Merge") {
            if !isCurrent { try await goTo(target) }
            let name = source.remote.map { "\($0)/\(source.name)" } ?? source.name
            return try await merge(["--no-ff", "-m", "Merge \(source.name) into \(target.name)", name])
        }
    }

    private func merge(_ arguments: [String]) async throws -> Bool {
        try await unstageAll()
        return try await finishing(git.attempt(["-c", "merge.conflictStyle=merge", "merge", "-q"] + arguments))
    }

    /// Git refuses to merge while anything is staged. The files themselves
    /// don't change, and undoing stages them again.
    private func unstageAll() async throws { try await git.run("reset", "-q") }

    /// Tells conflicts, which aren't a failure, from real ones.
    private func finishing(_ output: Git.Output) throws -> Bool {
        if output.isSuccess { return true }
        if exists("MERGE_HEAD") || exists("REVERT_HEAD") || exists("CHERRY_PICK_HEAD") { return false }
        throw GitFailure(output)
    }

    /// The last step, after all conflicts are decided.
    public func finishOperation() async throws {
        try await git.run("commit", "-q", "--no-edit")
        try await extendLastStep()
    }

    /// Goes back to before it started.
    public func stopOperation(_ operation: RepositoryState.Operation) async throws {
        let command = switch operation {
        case .merge: "merge"
        case .takeBack: "revert"
        case .copy: "cherry-pick"
        case .rebase: "rebase"
        }
        try await git.run(command, "--abort")
        // The saved step may belong to something else, if this was started in
        // the terminal, so only a matching one is dropped.
        if let title = try await lastUndo()?.title,
           (operation == .merge && ["Merge", "Pull"].contains(title)) || (operation == .takeBack && title == "Revert") {
            try await dropLastStep()
        }
    }

    public func continueRebase() async throws { try await git.run("rebase", "--continue") }

    // MARK: Going back

    /// Adds a commit that reverses another. Returns false on conflicts.
    @discardableResult
    public func takeBack(_ commit: CommitItem) async throws -> Bool {
        try await undoable("Revert") {
            try await unstageAll()
            let output = try await git.attempt(
                ["-c", "merge.conflictStyle=merge", "revert", "--no-edit"] + (commit.isMerge ? ["-m", "1"] : []) + [commit.id])
            return try finishing(output)
        }
    }

    /// Makes all files the way they were at a commit, as a new commit on top.
    /// Nothing in between is lost.
    public func goBack(to commit: CommitItem) async throws {
        let changes = try await git.run("status", "--porcelain", "-z", "--untracked-files=no").data
        if !changes.isEmpty {
            throw GitFailure(.changesInTheWay(changes.split(separator: 0).map { String(decoding: $0.dropFirst(3), as: UTF8.self) }))
        }
        try await undoable("Roll Back") {
            let id = try await git.run(
                ["commit-tree", "\(commit.id)^{tree}", "-p", "HEAD"], input: Data("Roll back to “\(commit.title)”\n".utf8)).line
            // Unlike a reset, this refuses to replace files Git doesn't know.
            try await git.run("merge", "-q", "--ff-only", id)
        }
    }

    // MARK: Servers

    public func fetch() async throws { try await git.run("fetch", "-q", "--all") }

    /// Gets the server's commits for this branch, such as from `origin/main`.
    /// Returns false on conflicts.
    @discardableResult
    public func getCommits(from upstream: String) async throws -> Bool {
        try await fetch()
        return try await undoable("Pull") { try await merge(["--no-edit", "refs/remotes/\(upstream)"]) }
    }

    public func push(_ branch: String, hasUpstream: Bool, remote: String) async throws {
        try await git.run(["push", "-q"] + (hasUpstream ? [] : ["-u"]) + [remote, "refs/heads/\(branch):refs/heads/\(try await pushName(branch, hasUpstream: hasUpstream))"])
    }

    /// The branch can have another name on the server.
    private func pushName(_ branch: String, hasUpstream: Bool) async throws -> String {
        guard hasUpstream else { return branch }
        let name = try await git.attempt(["config", "branch.\(branch).merge"]).line
        return name.hasPrefix("refs/heads/") ? String(name.dropFirst(11)) : branch
    }

    public func connect(to address: String) async throws {
        try await git.run("remote", "add", "--", "origin", address.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: Setting up

    /// Tells Git who's committing, for all projects on this Mac.
    public func setPerson(name: String, email: String) async throws {
        try await git.run("config", "--global", "user.name", name)
        try await git.run("config", "--global", "user.email", email)
    }

    /// Starts keeping history of a folder, leaving out the usual clutter.
    public static func create(in folder: URL, environment: [String: String]) async throws {
        try await Git(folder: folder, environment: environment).run("init", "-q", "-b", "main")
        let ignore = folder.appending(path: ".gitignore")
        if !FileManager.default.fileExists(atPath: ignore.path(percentEncoded: false)) {
            try Data(".DS_Store\nnode_modules/\ndist/\n__pycache__/\n.venv/\n.env\n.env.local\n".utf8).write(to: ignore)
        }
    }

    /// Removes a lock that a crashed command left behind. Only an old one, as
    /// a new one belongs to a command that's still running.
    public func clearOldLock() -> Bool {
        let lock = gitFolder.appending(path: "index.lock")
        guard let date = try? lock.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              date.timeIntervalSinceNow < -60 else { return false }
        return (try? FileManager.default.removeItem(at: lock)) != nil
    }
}

extension Repository {
    /// Stages a patch and nothing else.
    public func stage(patch: String) async throws {
        try await git.run(["apply", "--cached", "--recount", "--whitespace=nowarn", "-"], input: Data(patch.utf8))
    }

    /// Who last changed a line, counted from 0, of a file as it's being edited.
    /// Nil for a line that isn't committed.
    public func blame(path: String, line: Int, contents: String) async throws -> (author: String, date: Date, summary: String)? {
        let output = try await git.attempt(
            ["blame", "--porcelain", "-L", "\(line + 1),+1", "--contents", "-", "--", path], input: Data(contents.utf8))
        guard output.isSuccess, !output.text.hasPrefix("000000000000") else { return nil }
        var fields: [Substring: String] = [:]
        for entry in output.text.split(separator: "\n") {
            let parts = entry.split(separator: " ", maxSplits: 1)
            if parts.count == 2 { fields[parts[0]] = String(parts[1]) }
        }
        guard let author = fields["author"], let time = fields["author-time"].flatMap(Double.init) else { return nil }
        return (author, Date(timeIntervalSince1970: time), fields["summary"] ?? "")
    }
}
