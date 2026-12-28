import Foundation

/// How a repository was at one moment: branches, chosen files, and every file
/// that isn't ignored. Stored as an ordinary commit under its own name.
struct Snapshot: Equatable, Sendable {
    struct Record: Codable, Equatable {
        /// `refs/heads/main`, or the commit when not on a branch.
        var head: String
        var branches: [String: String]
        var title: String
        /// Only the history changed, so undoing leaves the files alone.
        var keepsFiles: Bool
        var message: String?
    }

    var record: Record
    /// All files, and the ones staged. Nil while there are conflicts.
    var files: String
    var staged: String?
}

/// The last action, for the Undo button.
public struct UndoStep: Equatable, Sendable {
    public let title: String
    /// The message of an undone commit, to put back in the text field.
    public let message: String?
    let name: String
}

extension Repository {
    private static let undoPrefix = "refs/codewindow/undo/"
    private static let redoPrefix = "refs/codewindow/redo/"
    private static let afterPrefix = "refs/codewindow/after/"
    /// New files bigger than this are left alone instead of copied.
    static let largestNewFile = 20_000_000

    /// Runs an action so that it can be undone.
    ///
    /// If the action fails and changed nothing, there's nothing to undo and
    /// the saved state is dropped again.
    @discardableResult
    func undoable<Result>(
        _ title: String, keepsFiles: Bool = false, message: String? = nil, _ action: () async throws -> Result
    ) async throws -> Result {
        let name = String(format: "%015ld", Int(Date().timeIntervalSince1970 * 1000))
        let before = try await takeSnapshot(title: title, keepsFiles: keepsFiles, message: message)
        try await store(before, as: Self.undoPrefix + name)
        do {
            let result = try await action()
            try await finishStep(name, after: before)
            return result
        } catch {
            try await finishStep(name, after: before)
            throw error
        }
    }

    private func finishStep(_ name: String, after before: Snapshot) async throws {
        var after = try await takeSnapshot(title: before.record.title, keepsFiles: before.record.keepsFiles)
        after.record.message = before.record.message
        if after == before, !exists("MERGE_HEAD"), !exists("REVERT_HEAD") {
            try await git.run("update-ref", "-d", Self.undoPrefix + name)
            return
        }
        try await store(after, as: Self.afterPrefix + name)
        for step in try await names(Self.redoPrefix) { try await git.run("update-ref", "-d", Self.redoPrefix + step) }
        try await removeOldSteps()
    }

    /// Updates what "after" means, once an unfinished merge is finished, so
    /// that undoing goes back to before the merge.
    func extendLastStep() async throws {
        guard let name = try await names(Self.undoPrefix).last else { return }
        let step = try await load(Self.undoPrefix + name)
        try await store(takeSnapshot(title: step.record.title, keepsFiles: false), as: Self.afterPrefix + name)
    }

    func dropLastStep() async throws {
        guard let name = try await names(Self.undoPrefix).last else { return }
        for prefix in [Self.undoPrefix, Self.afterPrefix] { _ = try await git.attempt(["update-ref", "-d", prefix + name]) }
    }

    public func lastUndo() async throws -> UndoStep? { try await lastStep(Self.undoPrefix) }
    public func lastRedo() async throws -> UndoStep? { try await lastStep(Self.redoPrefix) }

    private func lastStep(_ prefix: String) async throws -> UndoStep? {
        guard let name = try await names(prefix).last else { return nil }
        let record = try await load(prefix + name).record
        return UndoStep(title: record.title, message: record.message, name: name)
    }

    /// Goes back to before the last action. If anything changed since, it
    /// throws `changedSince` unless `force` is true.
    @discardableResult
    public func undo(force: Bool = false) async throws -> UndoStep? {
        try await step(from: Self.undoPrefix, to: Self.redoPrefix, force: force)
    }

    /// Does the last undone action again.
    @discardableResult
    public func redo(force: Bool = false) async throws -> UndoStep? {
        try await step(from: Self.redoPrefix, to: Self.undoPrefix, force: force)
    }

    private func step(from source: String, to target: String, force: Bool) async throws -> UndoStep? {
        guard let step = try await lastStep(source) else { return nil }
        let goal = try await load(source + step.name)
        let expected = try? await load(Self.afterPrefix + step.name)
        var current = try await takeSnapshot(title: step.title, keepsFiles: goal.record.keepsFiles)
        current.record.message = step.message

        if !force, let expected {
            let filesDiffer = !goal.record.keepsFiles && expected.files != current.files
            if filesDiffer || expected.record.branches != current.record.branches || expected.record.head != current.record.head {
                throw GitFailure(.changedSince)
            }
        }
        try await store(current, as: target + step.name)
        try await restore(goal, from: current, createdSince: expected?.record.branches ?? current.record.branches)
        // From now on, the restored state is what "after" means.
        try await store(takeSnapshot(title: step.title, keepsFiles: goal.record.keepsFiles), as: Self.afterPrefix + step.name)
        try await git.run("update-ref", "-d", source + step.name)
        return step
    }

    // MARK: Taking and restoring

    private func takeSnapshot(title: String, keepsFiles: Bool, message: String? = nil) async throws -> Snapshot {
        let headName = try await git.attempt(["symbolic-ref", "-q", "HEAD"])
        let head = headName.isSuccess ? headName.line : try await git.run("rev-parse", "HEAD").line
        let list = try await git.run("for-each-ref", "--format=%(refname) %(objectname)", "refs/heads")
        let branches = Dictionary(list.text.split(separator: "\n").map { line in
            let parts = line.split(separator: " ").map(String.init)
            return (parts[0], parts[1])
        }, uniquingKeysWith: { $1 })
        // This fails while there are conflicts.
        let staged = try await git.attempt(["write-tree"])
        return Snapshot(
            record: .init(head: head, branches: branches, title: title, keepsFiles: keepsFiles, message: message),
            files: try await treeOfAllFiles(), staged: staged.isSuccess ? staged.line : nil)
    }

    /// Saves all files with a list of its own, so what's staged isn't touched.
    private func treeOfAllFiles() async throws -> String {
        let index = gitFolder.appending(path: "codewindow-index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: index) }
        let original = gitFolder.appending(path: "index")
        // Starting from the real list makes this fast in big projects.
        if FileManager.default.fileExists(atPath: original.path(percentEncoded: false)) {
            try FileManager.default.copyItem(at: original, to: index)
        }
        let extra = ["GIT_INDEX_FILE": index.path(percentEncoded: false)]
        try await git.run(["add", "-u"], extra: extra)

        let new = try await git.run("ls-files", "-z", "--others", "--exclude-standard")
        let paths = new.data.split(separator: 0).filter { path in
            let url = root.appending(path: String(decoding: path, as: UTF8.self))
            return (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { $0 <= Self.largestNewFile } ?? true
        }
        if !paths.isEmpty {
            try await git.run(["add", "--pathspec-from-file=-", "--pathspec-file-nul"],
                              input: Data(paths.joined(separator: [0])), extra: extra)
        }
        return try await git.run(["write-tree"], extra: extra).line
    }

    private func store(_ snapshot: Snapshot, as name: String) async throws {
        let person = ["GIT_AUTHOR_NAME": "Code Window", "GIT_AUTHOR_EMAIL": "undo@codewindow.invalid",
                      "GIT_COMMITTER_NAME": "Code Window", "GIT_COMMITTER_EMAIL": "undo@codewindow.invalid"]
        func commit(_ tree: String, parents: [String], message: Data) async throws -> String {
            try await git.run(["commit-tree", "--no-gpg-sign", tree] + parents.flatMap { ["-p", $0] }, input: message, extra: person).line
        }
        let staged = try await commit(snapshot.staged ?? snapshot.files, parents: [],
                                      message: Data((snapshot.staged == nil ? "none" : "staged").utf8))
        // As parents, the old commits can't be cleaned up by Git.
        var parents = [staged] + Set(snapshot.record.branches.values).sorted()
        if !snapshot.record.head.hasPrefix("refs/"), !parents.contains(snapshot.record.head) { parents.append(snapshot.record.head) }
        let id = try await commit(snapshot.files, parents: parents, message: try JSONEncoder().encode(snapshot.record))
        try await git.run("update-ref", name, id)
    }

    private func load(_ name: String) async throws -> Snapshot {
        let output = try await git.run("log", "-1", "--format=%T%n%P%n%B", name)
        let lines = output.text.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        let staged = lines[1].split(separator: " ").first.map(String.init) ?? ""
        let details = try await git.run("log", "-1", "--format=%T %s", staged).line.split(separator: " ").map(String.init)
        return Snapshot(
            record: try JSONDecoder().decode(Snapshot.Record.self, from: Data(lines[2].trimmingCharacters(in: .whitespacesAndNewlines).utf8)),
            files: lines[0], staged: details.last == "none" ? nil : details[0])
    }

    private func restore(_ goal: Snapshot, from current: Snapshot, createdSince: [String: String]) async throws {
        // Leaves an unfinished merge. The files are put right below.
        for name in ["MERGE_HEAD", "MERGE_MODE", "MERGE_MSG", "AUTO_MERGE", "REVERT_HEAD", "CHERRY_PICK_HEAD"] {
            try? FileManager.default.removeItem(at: gitFolder.appending(path: name))
        }
        if !goal.record.keepsFiles {
            // With all current files listed, Git knows exactly which to
            // change, bring back or remove. Ignored files aren't listed.
            try await git.run("read-tree", "--reset", current.files)
            _ = try await git.attempt(["update-index", "-q", "--refresh"])
            try await git.run("read-tree", "--reset", "-u", goal.files)
        }
        var commands = goal.record.branches.map { "update \($0.key) \($0.value)" }
        commands += createdSince.keys.filter { goal.record.branches[$0] == nil && current.record.branches[$0] != nil }.map { "delete \($0)" }
        if goal.record.head.hasPrefix("refs/") {
            try await git.run("symbolic-ref", "HEAD", goal.record.head)
        } else {
            try await git.run("update-ref", "--no-deref", "HEAD", goal.record.head)
        }
        try await git.run("update-ref", "--stdin", input: Data((commands.joined(separator: "\n") + "\n").utf8))
        try await git.run("read-tree", "--reset", goal.staged ?? goal.files)
        _ = try await git.attempt(["update-index", "-q", "--refresh"])
    }

    private func names(_ prefix: String) async throws -> [String] {
        try await git.run("for-each-ref", "--format=%(refname)", prefix).text
            .split(separator: "\n").map { String($0.dropFirst(prefix.count)) }.sorted()
    }

    /// Keeps the last 50 steps, for 30 days at most.
    private func removeOldSteps() async throws {
        let all = try await names(Self.undoPrefix)
        let oldest = Int((Date().timeIntervalSince1970 - 30 * 86400) * 1000)
        for name in all.dropLast(50) + all.suffix(50).filter({ (Int($0) ?? .max) < oldest }) {
            for prefix in [Self.undoPrefix, Self.afterPrefix] { _ = try await git.attempt(["update-ref", "-d", prefix + name]) }
        }
    }
}
