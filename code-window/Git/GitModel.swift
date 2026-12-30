import Syntax
import AppKit
import GitClient
import Observation
import SwiftUI
import Workspace

/// The Git tab of one window: what the repository looks like, and everything
/// that can be done with it.
@Observable
final class GitModel: Identifiable {
    enum Phase: Equatable { case loading, noRepository, ready }

    /// A merge that's being shown before it happens.
    struct MergeRequest: Identifiable {
        let id = UUID()
        let source: Branch
        let target: Branch
        let preview: Repository.MergePreview
    }

    /// A new branch that needs a name.
    struct BranchRequest: Identifiable {
        let id = UUID()
        /// Where it starts, or nil for right here.
        var commit: CommitItem?
        /// Take this commit and all newer ones off the current branch.
        var movesCommits = false
    }

    enum Form: Identifiable {
        case person, server
        var id: Self { self }
    }

    let id = UUID()
    let folder: URL
    private(set) var phase = Phase.loading
    private(set) var state = RepositoryState()
    private(set) var undo: UndoStep?
    private(set) var redo: UndoStep?
    /// Goes up whenever something may have changed, so open diffs reload.
    private(set) var revision = 0
    /// What's happening right now, such as a push.
    private(set) var activity: LocalizedStringResource?
    var problem: GitProblem?

    /// The selected commit, or nil for the uncommitted changes.
    var selection: String?
    var mergeRequest: MergeRequest?
    var branchRequest: BranchRequest?
    var form: Form?
    /// Files that look like they shouldn't be committed, waiting for an answer.
    var riskyFiles: [FileChange] = []

    // The commit being written.
    var summary = ""
    var details = ""
    private var excludedFiles: Set<String> = []
    private var excludedChunks: [String: Set<String>] = [:]
    @ObservationIgnored private var lastStaged: Set<String> = []

    /// Called when there's another last commit than before.
    @ObservationIgnored var onHeadChange: (() -> Void)?
    /// The last committed version of a file.
    func committedText(of url: URL) async -> String? {
        (try? await repository?.committedText(of: url, at: reviewBase ?? "HEAD")) ?? nil
    }

    /// The commit that review and the change bars compare with, instead of
    /// the last one. Set by marking what has been reviewed.
    var reviewBase: String? {
        didSet {
            guard reviewBase != oldValue else { return }
            onHeadChange?()
        }
    }

    func changes(since commit: String) async -> [FileChange]? {
        try? await repository?.changes(since: commit)
    }

    /// Saves all open files. Returns false if one couldn't be saved.
    @ObservationIgnored var saveOpenFiles: (() -> Bool)?
    /// Types a command into a terminal tab, for logins that need a person.
    @ObservationIgnored var runInTerminal: ((String) -> Void)?
    @ObservationIgnored private var repository: Repository?

    private func relativePath(_ url: URL) -> String? {
        guard let root = repository?.root.path(percentEncoded: false) else { return nil }
        let prefix = root.hasSuffix("/") ? root : root + "/", full = url.path(percentEncoded: false)
        return full.hasPrefix(prefix) ? String(full.dropFirst(prefix.count)) : nil
    }

    func blame(_ url: URL, line: Int, contents: String) async -> (author: String, date: Date, summary: String)? {
        guard let repository, let path = relativePath(url) else { return nil }
        return try? await repository.blame(path: path, line: line, contents: contents)
    }

    /// Stages one run of changed lines.
    func stage(_ block: ChangeBlock, of url: URL, committed: String) {
        guard let repository, let path = relativePath(url) else { return }
        Task {
            do {
                try await repository.stage(patch: block.patch(path: path, old: committed))
                refresh()
            } catch {
                // Something else is already staged in the same place.
                NSSound.beep()
            }
        }
    }
    @ObservationIgnored private var environment: [String: String] = [:]
    @ObservationIgnored private var limit = 300
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var needsRefresh = false
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    /// What to do again once Git knows the person's name.
    @ObservationIgnored private var afterPerson: (() -> Void)?

    @ObservationIgnored private let loadedEnvironment: Task<[String: String], Never>

    init(folder: URL, environment: Task<[String: String], Never>) {
        self.folder = folder
        loadedEnvironment = environment
    }

    // MARK: Following the repository

    func start() {
        guard watchTask == nil else { return }
        watchTask = Task { [weak self, loadedEnvironment] in
            let environment = await loadedEnvironment.value
            guard let self, !Task.isCancelled else { return }
            self.environment = environment
            await findRepository()
            guard let gitFolder = repository?.gitFolder else { return }
            // Notices what's done in the terminal.
            for await changes in FolderWatcher.changes(in: gitFolder) {
                let objects = gitFolder.appending(path: "objects", directoryHint: .notDirectory)
                if changes.folders.contains(where: { !URL(filePath: $0).isInside(objects) }) || !changes.needRescan.isEmpty {
                    self.refresh()
                }
            }
        }
    }

    func stop() {
        watchTask?.cancel()
        refreshTask?.cancel()
    }

    private func findRepository() async {
        repository = try? await Repository.find(at: folder, environment: environment)
        if repository == nil { phase = .noRepository } else { await readNow() }
    }

    /// Reads everything again, soon. Many calls in a row lead to one read,
    /// and one more if something happens meanwhile.
    func refresh() {
        needsRefresh = true
        guard refreshTask == nil, repository != nil, activity == nil else { return }
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            while let self, needsRefresh, !Task.isCancelled, activity == nil { await readNow() }
            self?.refreshTask = nil
        }
    }

    private func readNow() async {
        guard let repository else { return }
        needsRefresh = false
        do {
            async let undo = repository.lastUndo()
            async let redo = repository.lastRedo()
            let new = try await repository.state(limit: limit)
            (self.undo, self.redo) = (try await undo, try await redo)
            followStaging(new)
            let hasMoved = phase != .ready || new.head != state.head
            defer { if hasMoved { onHeadChange?() } }
            if new != state {
                // A new commit drops into place.
                let isCalm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || phase == .loading
                withAnimation(isCalm ? nil : .snappy) { state = new }
                findBranchesOfCommits()
            }
            revision += 1
            phase = .ready
            if let selection, !new.commits.contains(where: { $0.id == selection }) { self.selection = nil }
        } catch is CancellationError {
        } catch {
            show(error)
            phase = .ready
        }
    }

    func showOlder() {
        limit += 500
        refresh()
    }

    /// Checks the server now and then, without a word if it can't be reached.
    func checkServer() async {
        while !Task.isCancelled {
            if phase == .ready, activity == nil, !state.remotes.isEmpty { try? await repository?.fetch() }
            try? await Task.sleep(for: .seconds(300))
        }
    }

    // MARK: Doing something

    /// Runs one action at a time, then reads the repository again. Open files
    /// are saved first, so what's on screen is what Git sees.
    private func perform(_ activity: LocalizedStringResource, _ action: @escaping (Repository) async throws -> Void) {
        guard let repository, self.activity == nil, saveOpenFiles?() != false else { return }
        self.activity = activity
        problem = nil
        Task {
            do { try await action(repository) } catch { show(error) }
            await readNow()
            self.activity = nil
            if needsRefresh { refresh() }
        }
    }

    private func show(_ error: any Error) {
        let failure = error as? GitFailure ?? GitFailure(.other, details: error.localizedDescription)
        problem = GitProblem(failure, model: self)
    }

    var serverName: String { (server ?? state.remotes.first)?.displayName ?? String(localized: "the server") }

    private var server: Remote? {
        let name = state.upstream?.split(separator: "/").first.map(String.init) ?? "origin"
        return state.remotes.first { $0.name == name }
    }

    var currentBranch: Branch? { state.branches.first { !$0.isRemote && $0.name == state.branch } }
    var selectedCommit: CommitItem? { state.commits.first { $0.id == selection } }

    /// The commits the current branch is made of.
    private(set) var ownHistory: Set<String> = []
    /// Which other branch a commit belongs to, for commits that aren't in the
    /// current one.
    @ObservationIgnored private var homes: [String: Branch] = [:]

    private func findBranchesOfCommits() {
        let parents = Dictionary(state.commits.map { ($0.id, $0.parents) }, uniquingKeysWith: { $1 })
        var own: Set<String> = [], next = [state.head].compactMap { $0 }
        while let id = next.popLast() {
            if own.insert(id).inserted { next += parents[id] ?? [] }
        }
        ownHistory = own
        homes = [:]
        for branch in state.branches.sorted(by: { !$0.isRemote && $1.isRemote }) {
            var id: String? = branch.commit
            while let current = id, !own.contains(current), homes[current] == nil {
                homes[current] = branch
                id = parents[current]?.first
            }
        }
    }

    /// The branch to work on after clicking a commit: one that has its name
    /// there, or else the one the commit belongs to. Nil if you're on it.
    func home(of commit: CommitItem) -> Branch? {
        if commit.labels.contains(where: \.isCurrent) { return nil }
        return commit.labels.first { $0.name != state.branch }.flatMap { branch($0) } ?? homes[commit.id]
    }

    func branch(_ label: BranchLabel) -> Branch? {
        state.branches.first { $0.name == label.name && $0.remote == label.remote }
    }

    // MARK: Committing

    var includedFiles: [FileChange] { state.changes.filter { !excludedFiles.contains($0.path) } }
    var canCommit: Bool {
        !includedFiles.isEmpty && !summary.trimmingCharacters(in: .whitespaces).isEmpty && state.operation == nil && activity == nil
    }

    func isIncluded(_ file: FileChange) -> Binding<Bool> {
        Binding { !self.excludedFiles.contains(file.path) } set: { isOn in
            if isOn { self.excludedFiles.remove(file.path) } else { self.excludedFiles.insert(file.path) }
        }
    }

    func isIncluded(_ chunk: FileDiff.Chunk, of file: FileChange) -> Binding<Bool> {
        Binding { self.excludedChunks[file.path]?.contains(chunk.key) != true } set: { isOn in
            if isOn { self.excludedChunks[file.path]?.remove(chunk.key) } else {
                self.excludedChunks[file.path, default: []].insert(chunk.key)
            }
        }
    }

    func setAllIncluded(_ isOn: Bool) { excludedFiles = isOn ? [] : Set(state.changes.map(\.path)) }

    /// If something was staged in the terminal, only that is ticked.
    private func followStaging(_ new: RepositoryState) {
        let staged = Set(new.changes.filter(\.isStaged).map(\.path))
        if staged != lastStaged, !staged.isEmpty, new.operation == nil {
            excludedFiles = Set(new.changes.map(\.path)).subtracting(staged)
        }
        lastStaged = staged
        let paths = Set(new.changes.map(\.path))
        excludedFiles.formIntersection(paths)
        excludedChunks = excludedChunks.filter { paths.contains($0.key) }
    }

    func commit(evenIfRisky: Bool = false) {
        guard canCommit else { return }
        let files = includedFiles
        if !evenIfRisky {
            riskyFiles = files.filter { isRisky($0) }
            if !riskyFiles.isEmpty { return }
        }
        let title = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let more = details.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = more.isEmpty ? title : title + "\n\n" + more
        let chunks = excludedChunks
        perform("Committing…") { [self] repository in
            do {
                try await repository.commit(.init(files: files, excludedChunks: chunks), message: message)
                (summary, details) = ("", "")
                (excludedFiles, excludedChunks) = ([], [:])
            } catch let failure as GitFailure where failure.reason == .unknownPerson {
                afterPerson = { [weak self] in self?.commit(evenIfRisky: true) }
                form = .person
            }
        }
    }

    func leaveOutRisky() {
        excludedFiles.formUnion(riskyFiles.map(\.path))
        riskyFiles = []
    }

    /// New files that usually hold secrets, or that servers refuse for their size.
    private func isRisky(_ file: FileChange) -> Bool {
        guard file.kind == .new else { return false }
        let name = file.name.lowercased()
        let isExample = ["example", "sample", "template"].contains { name.contains($0) }
        if !isExample, name == ".env" || name.hasPrefix(".env.") { return true }
        if ["pem", "key", "p12", "pfx"].contains((name as NSString).pathExtension) { return true }
        if ["id_rsa", "id_ed25519", "id_ecdsa"].contains(name) { return true }
        let size = try? url(of: file).resourceValues(forKeys: [.fileSizeKey]).fileSize
        return (size ?? 0) > 50_000_000
    }

    func discard(_ files: [FileChange]) {
        perform("Discarding changes…") { try await $0.discard(files) }
    }

    func url(of file: FileChange) -> URL {
        (repository?.root ?? folder).appending(path: file.path, directoryHint: .notDirectory)
    }

    /// The kinds of the changed files by full path, for the explorer.
    var marks: [String: FileChange.Kind] {
        Dictionary(state.changes.map { (url(of: $0).plainPath, $0.kind) }, uniquingKeysWith: { $1 })
    }

    // MARK: Looking

    /// All files `.gitignore` doesn't leave out, relative to the folder. Nil
    /// if there's no repository.
    func fileNames() async -> [String]? { try? await repository?.fileNames(in: folder) }

    func diff(of file: FileChange, in commit: CommitItem?) async -> FileDiff? {
        if let commit { return try? await repository?.diff(of: file, in: commit) }
        return try? await repository?.diff(of: file)
    }

    func files(in commit: CommitItem) async -> [FileChange] { (try? await repository?.files(in: commit)) ?? [] }

    // MARK: Undo

    func undoLast(force: Bool = false) {
        guard let undo else { return }
        let movesHistory = ["Commit", "Merge", "Revert", "Roll Back"].contains(undo.title)
        if !force, movesHistory, state.operation == nil, state.upstream != nil,
           let head = state.commits.first(where: { $0.id == state.head }), !head.isOnlyHere {
            problem = .alreadyPushed(head, model: self)
            return
        }
        perform("Undoing…") { [self] repository in
            let step = try await repository.undo(force: force)
            // So a commit can be written again without typing it again.
            if step?.title == "Commit", let message = step?.message, summary.isEmpty {
                let parts = message.split(separator: "\n\n", maxSplits: 1).map(String.init)
                summary = parts.first ?? ""
                details = parts.count > 1 ? parts[1] : ""
                selection = nil
            }
        }
    }

    func redoLast(force: Bool = false) {
        perform("Redoing…") { [self] repository in
            do { try await repository.redo(force: force) } catch let failure as GitFailure where failure.reason == .changedSince {
                problem = .redoAnyway(model: self)
            }
        }
    }

    // MARK: Branches

    func switchTo(_ branch: Branch) {
        // A branch on the server that's also here means the one here.
        let target = state.branches.first { !$0.isRemote && $0.name == branch.name } ?? branch
        guard target.name != state.branch else { return }
        perform("Switching to \(target.name)…") { [self] repository in
            do { try await repository.switchTo(target) } catch let failure as GitFailure {
                guard case .changesInTheWay(let files) = failure.reason, state.branch != nil else { throw failure }
                problem = .inTheWay(files, of: target, model: self)
            }
        }
    }

    func setAsideAndSwitch(to branch: Branch) {
        guard let current = state.branch else { return }
        perform("Switching to \(branch.name)…") { try await $0.setAsideAndSwitch(to: branch, from: current) }
    }

    func bringBack() {
        guard let branch = state.branch else { return }
        perform("Restoring changes…") { try await $0.bringBack(on: branch) }
    }

    func createBranch(named name: String, for request: BranchRequest) {
        guard let commit = request.commit else {
            return perform("Creating branch…") { try await $0.createBranch(name) }
        }
        if request.movesCommits, let current = state.branch {
            perform("Moving commits…") { try await $0.moveCommits(from: commit, on: current, to: name) }
        } else {
            perform("Creating branch…") { try await $0.createBranch(name, at: commit.id) }
        }
    }

    func delete(_ branch: Branch) {
        perform("Deleting \(branch.name)…") { try await $0.deleteBranch(branch.name) }
    }

    /// Whether a commit and everything newer can move to another branch:
    /// it's on this branch's own line, and nobody else has it yet.
    func canMove(_ commit: CommitItem) -> Bool {
        guard state.branch != nil, !commit.parents.isEmpty, state.operation == nil else { return false }
        var next = state.head
        while let id = next, let item = state.commits.first(where: { $0.id == id }) {
            guard item.isOnlyHere || state.remotes.isEmpty else { return false }
            if id == commit.id { return true }
            next = item.parents.first
        }
        return false
    }

    // MARK: Merging

    func askToMerge(_ source: Branch, into target: Branch) {
        guard let repository, state.operation == nil, source.id != target.id else { return }
        Task {
            do {
                let name = source.remote.map { "\($0)/\(source.name)" } ?? source.name
                let preview = try await repository.previewMerge(of: name, into: target.name)
                if preview.commits.isEmpty {
                    problem = .nothingToMerge(source, target)
                } else {
                    mergeRequest = MergeRequest(source: source, target: target, preview: preview)
                }
            } catch { show(error) }
        }
    }

    func merge(_ request: MergeRequest) {
        mergeRequest = nil
        let isCurrent = request.target.name == state.branch
        perform("Merging \(request.source.name)…") { [self] repository in
            try await repository.merge(request.source, into: request.target, isCurrent: isCurrent)
            selection = nil
        }
    }

    func conflict(in file: FileChange) async -> ConflictedFile? { try? await repository?.conflict(in: file) }

    func resolve(_ conflict: ConflictedFile, thenFinish: Bool) {
        perform("Saving…") { repository in
            try await repository.resolve(conflict)
            if thenFinish { try await repository.finishOperation() }
        }
    }

    /// Accepts a file the way it is now, after editing it by hand.
    func acceptAsItIs(_ file: FileChange) {
        perform("Saving…") { try await $0.markResolved(file.path) }
    }

    func finishOperation() { perform("Finishing…") { try await $0.finishOperation() } }
    func continueRebase() { perform("Continuing…") { try await $0.continueRebase() } }

    func stopOperation() {
        guard let operation = state.operation else { return }
        perform("Cancelling…") { try await $0.stopOperation(operation) }
    }

    // MARK: Going back

    func takeBack(_ commit: CommitItem) {
        perform("Reverting…") { [self] repository in
            try await repository.takeBack(commit)
            selection = nil
        }
    }

    func goBack(to commit: CommitItem) {
        perform("Rolling back…") { [self] repository in
            try await repository.goBack(to: commit)
            selection = nil
        }
    }

    // MARK: Servers

    func push() {
        guard let branch = state.branch else { return }
        let remote = server?.name ?? state.remotes.first?.name ?? "origin", hasUpstream = state.upstream != nil
        perform("Pushing to \(serverName)…") { repository in
            do { try await repository.push(branch, hasUpstream: hasUpstream, remote: remote) } catch let failure as GitFailure {
                // Learn what the server has, so the next step can be offered.
                if failure.reason == .serverIsAhead { try? await repository.fetch() } else { throw failure }
            }
        }
    }

    func pull(thenPush: Bool = false) {
        guard let branch = state.branch, let upstream = state.upstream else { return }
        let remote = server?.name ?? "origin"
        perform("Pulling from \(serverName)…") { repository in
            let isDone = try await repository.getCommits(from: upstream)
            if thenPush, isDone { try await repository.push(branch, hasUpstream: true, remote: remote) }
        }
    }

    func fetchNow() { perform("Fetching from \(serverName)…") { try await $0.fetch() } }

    /// The same push in a terminal, where a password can be typed.
    func pushInTerminal() {
        guard let branch = state.branch else { return }
        let remote = server?.name ?? state.remotes.first?.name ?? "origin"
        problem = nil
        runInTerminal?("git push" + (state.upstream == nil ? " -u" : "") + " " + ShellCommand.quote(remote) + " " + ShellCommand.quote(branch))
    }

    func connect(to address: String) { perform("Connecting…") { try await $0.connect(to: address) } }

    // MARK: Setting up

    func setPerson(name: String, email: String) {
        let next = afterPerson
        afterPerson = nil
        perform("Saving…") { try await $0.setPerson(name: name, email: email) }
        Task {
            while activity != nil { try? await Task.sleep(for: .milliseconds(50)) }
            next?()
        }
    }

    func createRepository() {
        Task {
            do {
                try await Repository.create(in: folder, environment: environment)
                watchTask?.cancel()
                watchTask = nil
                phase = .loading
                start()
            } catch { show(error) }
        }
    }

    func clearOldLock() {
        problem = repository?.clearOldLock() == true ? nil : problem
        refresh()
    }

    #if DEBUG
    /// Made-up contents for previews.
    init(sample: RepositoryState, undo: UndoStep? = nil) {
        folder = URL(filePath: "/")
        loadedEnvironment = Task { [:] }
        state = sample
        phase = .ready
        self.undo = undo
        findBranchesOfCommits()
    }
    #endif
}
