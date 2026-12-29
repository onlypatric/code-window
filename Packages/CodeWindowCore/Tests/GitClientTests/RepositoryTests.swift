import Foundation
import Testing
@testable import GitClient

struct ReadingTests {
    @Test func comparesWithTheLastCommit() async throws {
        let test = try await TestRepository()
        let url = test.repository.root.appending(path: "a [1].txt", directoryHint: .notDirectory)
        try test.write("a [1].txt", "one\n")
        #expect(try await test.repository.committedText(of: url) == nil)
        try test.write(".gitignore", "secret\n")
        try await test.commitAll("First")
        try test.write("a [1].txt", "two\n")
        #expect(try await test.repository.committedText(of: url) == "one\n")
        for (name, expected) in [("new", ""), ("secret", nil as String?)] {
            try test.write(name, "x")
            let url = test.repository.root.appending(path: name, directoryHint: .notDirectory)
            #expect(try await test.repository.committedText(of: url) == expected)
        }
    }

    @Test func aNewRepositoryHasNoCommits() async throws {
        let test = try await TestRepository()
        try test.write("a b/è 👋.txt", "one\ntwo")
        let state = try await test.repository.state()
        #expect(state.branch == "main" && state.head == nil && state.commits.isEmpty)
        #expect(state.changes == [FileChange(path: "a b/è 👋.txt", kind: .new, added: 2)])
        #expect(Situation(state) == .noCommits)
    }

    @Test func changesAreDescribed() async throws {
        let test = try await TestRepository()
        for name in ["edited", "deleted", "staged"] { try test.write(name, "1\n2\n") }
        try await test.commitAll("First")
        try test.write("edited", "1\nX\nY\n")
        try test.delete("deleted")
        try test.write("staged", "1\n")
        try await test.repository.git.run("add", "staged")
        try test.write("new", "n\n")
        #expect(try await test.repository.state().changes == [
            FileChange(path: "deleted", kind: .deleted, removed: 2),
            FileChange(path: "edited", kind: .edited, added: 2, removed: 1),
            FileChange(path: "new", kind: .new, added: 1),
            FileChange(path: "staged", kind: .edited, removed: 1, isStaged: true),
        ])
    }

    @Test func historyHasLabelsAndKnowsWhatIsOnlyHere() async throws {
        let test = try await TestRepository()
        try test.write("a", "1")
        try await test.commitAll("First\n\nWith details\nin two lines")
        try await test.createServer()
        try await test.repository.push("main", hasUpstream: false, remote: "origin")
        try test.write("a", "2")
        try await test.commitAll("Second")

        let state = try await test.repository.state()
        #expect(state.commits.map(\.title) == ["Second", "First"])
        #expect(state.commits[1].details == "With details\nin two lines")
        #expect(state.commits.map(\.isOnlyHere) == [true, false])
        #expect(state.commits[0].labels == [BranchLabel(name: "main", place: .here, isCurrent: true)])
        #expect(state.commits[1].labels == [BranchLabel(name: "main", place: .online, remote: "origin")])
        #expect(Situation(state) == .commitsToPush(1))

        try await test.repository.push("main", hasUpstream: true, remote: "origin")
        let pushed = try await test.repository.state()
        #expect(pushed.commits[0].labels == [BranchLabel(name: "main", place: .both, isCurrent: true)])
        #expect(Situation(pushed) == .upToDate)
        #expect(try await test.repository.files(in: pushed.commits[1]) == [FileChange(path: "a", kind: .new, added: 1)])
    }

    @Test(arguments: [
        ("git@github.com:me/app.git", "GitHub"), ("https://github.com/me/app", "GitHub"),
        ("me@git.work.example:team/app.git", "git.work.example"), ("ssh://me@build.local:2222/srv/app.git", "build.local"),
        ("work:app.git", "work"), ("/Volumes/Backup/app.git", "app"),
    ])
    func serversHaveNames(address: String, name: String) {
        #expect(Remote(name: "origin", address: address).displayName == name)
    }

    @Test func ignoredFilesArentListed() async throws {
        let test = try await TestRepository()
        for name in ["src/a.js", "src/è 1.js", "build/out.js", "b.js"] { try test.write(name, "1") }
        try test.write(".gitignore", "build/\n")
        #expect(try await Set(test.repository.fileNames(in: test.folder)) == [".gitignore", "b.js", "src/a.js", "src/è 1.js"])
        #expect(try await Set(test.repository.fileNames(in: test.folder.appending(path: "src"))) == ["a.js", "è 1.js"])
    }

    @Test func diffsSplitIntoChunks() async throws {
        let test = try await TestRepository()
        let lines = (1...30).map(String.init)
        try test.write("f", lines.joined(separator: "\n"))
        try await test.commitAll("First")
        var edited = lines
        edited[1] = "two"
        edited.remove(at: 25)
        try test.write("f", edited.joined(separator: "\n"))
        let diff = try await test.repository.diff(of: FileChange(path: "f", kind: .edited))
        #expect(diff.chunks.count == 2)
        #expect(diff.chunks[0].lines.filter { $0.kind != .same }.map(\.text) == ["2", "two"])
        #expect(diff.chunks[1].lines.first { $0.kind == .removed }?.number == 26)

        try test.write("new.txt", "a\r\nb")
        let new = try await test.repository.diff(of: FileChange(path: "new.txt", kind: .new))
        #expect(new.chunks[0].lines.map(\.text) == ["a", "b"])
    }
}

struct CommitTests {
    @Test func onlyWhatIsTickedIsCommitted() async throws {
        let test = try await TestRepository()
        for name in ["a", "b", "c"] { try test.write(name, "1\n") }
        try await test.commitAll("First")
        for name in ["a", "b", "-new"] { try test.write(name, "2\n") }
        try test.delete("c")
        // Staged in the terminal, but not ticked in the app.
        try await test.repository.git.run("add", "b")

        let changes = try await test.repository.state().changes
        try await test.repository.commit(.init(files: changes.filter { $0.path != "b" }), message: "Second")
        let state = try await test.repository.state()
        #expect(state.changes.map(\.path) == ["b"])
        #expect(try await test.repository.files(in: state.commits[0]).map(\.path) == ["-new", "a", "c"])
    }

    @Test(arguments: ["\n", "\r\n"])
    func singleChunksCanBeLeftOut(lineEnding: String) async throws {
        let test = try await TestRepository()
        var lines = (1...30).map(String.init)
        try test.write("f", lines.joined(separator: lineEnding))
        try await test.commitAll("First")
        lines[1] = "changed"; lines[15] = "left out"; lines[29] = "è at the end"
        let edited = lines.joined(separator: lineEnding)
        try test.write("f", edited)

        let file = try #require(try await test.repository.state().changes.first)
        let diff = try await test.repository.diff(of: file)
        #expect(diff.chunks.count == 3)
        try await test.repository.commit(
            .init(files: [file], excludedChunks: ["f": [diff.chunks[1].key]]), message: "Two of three")

        lines[15] = "16"
        #expect(try await test.repository.git.run("show", "HEAD:f").text == lines.joined(separator: lineEnding))
        #expect(test.read("f") == edited)
        #expect(try await test.repository.diff(of: file).chunks.count == 1)
    }

    @Test func aRefusedCommitChangesNothing() async throws {
        let test = try await TestRepository()
        for name in ["a", "b"] { try test.write(name, "1") }
        try await test.commitAll("First")
        for name in ["a", "b"] { try test.write(name, "2") }
        try await test.repository.git.run("add", "a")
        let hook = test.folder.appending(path: ".git/hooks/pre-commit")
        try Data("#!/bin/sh\necho 'tests failed' >&2\nexit 1\n".utf8).write(to: hook)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)

        let before = try await test.fingerprint()
        let undo = try await test.repository.lastUndo()
        let failure = await #expect(throws: GitFailure.self) { try await test.commitAll("Second") }
        #expect(failure?.reason == .hookRefused && failure?.details.contains("tests failed") == true)
        #expect(try await test.fingerprint() == before)
        #expect(try await test.repository.lastUndo() == undo)
    }
}

struct UndoTests {
    /// Two branches, staged and unstaged edits, a new file, an ignored one
    /// and a deleted one.
    private func busyRepository() async throws -> TestRepository {
        let test = try await TestRepository()
        for name in ["a", "b", "c", "gone"] { try test.write(name, "1\n") }
        try test.write(".gitignore", "ignored\n")
        try await test.commitAll("First")
        try await test.repository.createBranch("other")
        try test.write("other-file", "x\n")
        try await test.commitAll("On other")
        try await test.repository.switchTo(test.branch("main"))
        try test.write("a", "staged\n")
        try await test.repository.git.run("add", "a")
        try test.write("a", "staged and edited\n")
        try test.write("folder/new", "new\n")
        try test.write("ignored", "secret\n")
        try test.delete("gone")
        return test
    }

    enum Action: CaseIterable { case commit, partCommit, discard, createBranch, switchBranch, merge, delete }

    @Test(arguments: Action.allCases)
    func everythingCanBeUndoneAndRedone(action: Action) async throws {
        let test = try await busyRepository(), repository = test.repository
        let state = try await repository.state()
        let before = try await test.fingerprint()
        switch action {
        case .commit: try await repository.commit(.init(files: state.changes), message: "Hello")
        case .partCommit: try await repository.commit(.init(files: [state.changes[0]]), message: "Hello")
        case .discard: try await repository.discard(state.changes)
        case .createBranch: try await repository.createBranch("try/this")
        case .switchBranch: try await repository.switchTo(test.branch("other"))
        case .merge: try await repository.merge(test.branch("other"), into: test.branch("main"), isCurrent: true)
        case .delete: try await repository.deleteBranch("other")
        }
        let after = try await test.fingerprint()
        #expect(before != after)
        try await repository.undo()
        #expect(try await test.fingerprint() == before)
        #expect(try await repository.lastRedo() != nil)
        try await repository.redo()
        #expect(try await test.fingerprint() == after)
        try await repository.undo()
        #expect(try await test.fingerprint() == before)
        #expect(test.read("ignored") == "secret\n")
    }

    @Test func undoingACommitKeepsLaterEditsAndTheMessage() async throws {
        let test = try await TestRepository()
        try test.write("a", "1")
        try await test.commitAll("First")
        try test.write("a", "2")
        try await test.commitAll("Second")
        try test.write("a", "3")
        #expect(try await test.repository.undo()?.message == "Second")
        #expect(test.read("a") == "3")
        #expect(try await test.repository.state().commits.map(\.title) == ["First"])
        // And again, back to an empty repository.
        try await test.repository.undo()
        #expect(try await test.repository.state().head == nil)
        #expect(test.read("a") == "3")
    }

    @Test func undoAsksWhenFilesChangedSince() async throws {
        let test = try await busyRepository()
        try await test.repository.discard([FileChange(path: "a", kind: .edited)])
        try test.write("b", "written after\n")
        let failure = await #expect(throws: GitFailure.self) { try await test.repository.undo() }
        #expect(failure?.reason == .changedSince)
        #expect(test.read("b") == "written after\n")
        try await test.repository.undo(force: true)
        #expect(test.read("a") == "staged and edited\n" && test.read("b") == "1\n")
        // Even that isn't lost.
        try await test.repository.redo(force: true)
        #expect(test.read("b") == "written after\n")
    }

    @Test func savedStatesStayPrivate() async throws {
        let test = try await busyRepository()
        try await test.createServer()
        try await test.repository.push("main", hasUpstream: false, remote: "origin")
        let there = try await Git(folder: test.server, environment: test.environment).run("for-each-ref", "--format=%(refname)").line
        #expect(there == "refs/heads/main")
        #expect(try await test.repository.state().commits.allSatisfy { $0.author == "Ada" })
    }
}

struct BranchTests {
    @Test func changesInTheWayAreNamedAndCanBeSetAside() async throws {
        let test = try await TestRepository(), repository = test.repository
        try test.write("a", "1")
        try await test.commitAll("First")
        try await repository.createBranch("other")
        try test.write("a", "other")
        try await test.commitAll("Second")
        let other = try await test.branch("other")
        try await repository.switchTo(test.branch("main"))
        try test.write("a", "mine")
        try test.write("new", "new")

        let failure = await #expect(throws: GitFailure.self) { try await repository.switchTo(other) }
        #expect(failure?.reason == .changesInTheWay(["a"]))
        try await repository.setAsideAndSwitch(to: other, from: "main")
        #expect(test.read("a") == "other" && test.read("new") == nil)
        #expect(try await !repository.state().hasSetAside)
        try await repository.switchTo(test.branch("main"))
        #expect(Situation(try await repository.state()) == .setAside)
        try await repository.bringBack(on: "main")
        #expect(test.read("a") == "mine" && test.read("new") == "new")
        #expect(try await !repository.state().hasSetAside)
    }

    @Test func commitsCanMoveToANewBranch() async throws {
        let test = try await TestRepository()
        for number in 1...3 { try test.write("a", "\(number)"); try await test.commitAll("\(number)") }
        try test.write("b", "not committed")
        let second = try await test.repository.state().commits[1]
        try await test.repository.moveCommits(from: second, on: "main", to: "idea")
        let state = try await test.repository.state()
        #expect(state.branch == "idea" && test.read("a") == "3" && test.read("b") == "not committed")
        #expect(state.commits.first { $0.title == "1" }?.labels.map(\.name) == ["main"])
        try await test.repository.undo()
        #expect(try await test.repository.state().branch == "main")
        #expect(try await test.repository.state().commits.count == 3)
    }

    @Test(arguments: ["", "-x", "a b", "a..b"])
    func badNamesAreRefused(name: String) async throws {
        let test = try await TestRepository()
        let failure = await #expect(throws: GitFailure.self) { try await test.repository.createBranch(name) }
        #expect(failure?.reason == .invalidName)
    }

    @Test func goingBackKeepsTheHistory() async throws {
        let test = try await TestRepository()
        try test.write("a", "1"); try test.write("old", "x")
        try await test.commitAll("First")
        try test.write("a", "2"); try test.delete("old"); try test.write("added", "y")
        try await test.commitAll("Second")
        let first = try await test.repository.state().commits[1]

        try test.write("a", "unsaved")
        await #expect(throws: GitFailure.self) { try await test.repository.goBack(to: first) }
        #expect(test.read("a") == "unsaved")
        try test.write("a", "2")

        try await test.repository.goBack(to: first)
        #expect(test.read("a") == "1" && test.read("old") == "x" && test.read("added") == nil)
        #expect(try await test.repository.state().commits.map(\.title) == ["Roll back to “First”", "Second", "First"])
        try await test.repository.undo()
        #expect(test.read("a") == "2" && test.read("added") == "y")
    }

    @Test func takingBackReversesOneCommit() async throws {
        let test = try await TestRepository()
        try test.write("a", "1"); try await test.commitAll("First")
        try test.write("b", "1"); try await test.commitAll("Second")
        try test.write("c", "1"); try await test.commitAll("Third")
        #expect(try await test.repository.takeBack(test.repository.state().commits[1]))
        #expect(test.read("b") == nil && test.read("c") == "1")
    }
}

struct MergeTests {
    /// `main` and `other` changed the same two places in `f`, and `main`
    /// edited `d`, which `other` deleted.
    private func diverged() async throws -> TestRepository {
        let test = try await TestRepository()
        let lines = (1...20).map(String.init)
        func text(_ first: String, _ second: String) -> String {
            var lines = lines
            lines[2] = first; lines[15] = second
            return lines.joined(separator: "\r\n") + "\r\n"
        }
        try test.write("f", text("3", "16")); try test.write("d", "1\n")
        try await test.commitAll("First")
        try await test.repository.createBranch("other")
        try test.write("f", text("other 3", "other 16")); try test.delete("d")
        try await test.commitAll("Other")
        try await test.repository.switchTo(test.branch("main"))
        try test.write("f", text("main 3", "main 16")); try test.write("d", "2\n")
        try await test.commitAll("Main")
        return test
    }

    @Test func aPreviewChangesNothing() async throws {
        let test = try await diverged()
        let before = try await test.fingerprint()
        let preview = try await test.repository.previewMerge(of: "other", into: "main")
        #expect(preview.commits.map(\.title) == ["Other"] && preview.conflicts.sorted() == ["d", "f"])
        #expect(try await test.fingerprint() == before)
    }

    @Test func conflictsAreDecidedOneByOne() async throws {
        let test = try await diverged(), repository = test.repository
        let before = try await test.fingerprint()
        #expect(try await !repository.merge(test.branch("other"), into: test.branch("main"), isCurrent: true))
        let state = try await repository.state()
        #expect(Situation(state) == .conflicts(2) && state.incomingName == "other")

        var file = try await repository.conflict(in: state.conflicts[1])
        #expect(file.places.map(\.mine) == ["main 3\r\n", "main 16\r\n"])
        #expect(repository.hasMarkers("f"))
        file.places[0].choice = .theirs
        try await repository.resolve(file)
        #expect(repository.hasMarkers("f"), "Nothing is written until all places are decided")
        file.places[1].choice = .both
        try await repository.resolve(file)
        var lines = (1...20).map(String.init)
        lines[2] = "other 3"; lines[15] = "main 16\r\nother 16"
        #expect(test.read("f") == lines.joined(separator: "\r\n") + "\r\n")

        var deleted = try await repository.conflict(in: state.conflicts[0])
        #expect(deleted.isWholeFile && deleted.places[0].theirs == "deleted")
        deleted.places[0].choice = .theirs
        try await repository.resolve(deleted)
        #expect(test.read("d") == nil)

        #expect(Situation(try await repository.state()) == .readyToFinish(.merge))
        try await repository.finishOperation()
        #expect(try await repository.state().commits[0].title == "Merge other into main")
        // One undo goes back to before the whole merge.
        try await repository.undo()
        #expect(try await test.fingerprint() == before)
    }

    @Test func stoppingPutsEverythingBack() async throws {
        let test = try await diverged()
        let before = try await test.fingerprint(), undo = try await test.repository.lastUndo()
        try await test.repository.merge(test.branch("other"), into: test.branch("main"), isCurrent: true)
        try await test.repository.stopOperation(.merge)
        #expect(try await test.fingerprint() == before)
        #expect(try await test.repository.lastUndo() == undo)
    }

    @Test func undoWorksInTheMiddleOfAMerge() async throws {
        let test = try await diverged()
        let before = try await test.fingerprint()
        try await test.repository.merge(test.branch("other"), into: test.branch("main"), isCurrent: true)
        try await test.repository.undo()
        #expect(try await test.fingerprint() == before)
        #expect(try await test.repository.state().operation == nil)
    }
}

struct ServerTests {
    @Test func whenBothHaveCommits() async throws {
        let ada = try await TestRepository()
        try ada.write("a", "1"); try await ada.commitAll("First")
        try await ada.createServer()
        #expect(Situation(try await ada.repository.state()) == .newBranchToPush)
        try await ada.repository.push("main", hasUpstream: false, remote: "origin")

        let bob = try await TestRepository(cloneOf: ada)
        try bob.write("b", "1"); try await bob.commitAll("From Bob")
        try await bob.repository.push("main", hasUpstream: true, remote: "origin")

        try ada.write("c", "1"); try await ada.commitAll("From Ada")
        let failure = await #expect(throws: GitFailure.self) {
            try await ada.repository.push("main", hasUpstream: true, remote: "origin")
        }
        #expect(failure?.reason == .serverIsAhead)
        try await ada.repository.fetch()
        #expect(Situation(try await ada.repository.state()) == .bothHaveCommits(ahead: 1, behind: 1))
        #expect(try await ada.repository.getCommits(from: "origin/main"))
        #expect(ada.read("b") == "1")
        try await ada.repository.push("main", hasUpstream: true, remote: "origin")
        #expect(Situation(try await ada.repository.state()) == .upToDate)
        withExtendedLifetime(bob) {}
    }

    @Test func aBranchPushedFromTheTerminalIsRecognized() async throws {
        let ada = try await TestRepository()
        try ada.write("a", "1"); try await ada.commitAll("First")
        try await ada.createServer()
        // Without -u, Git doesn't connect the two.
        try await ada.repository.git.run("push", "-q", "origin", "main")
        #expect(try await ada.repository.state().commits[0].labels == [BranchLabel(name: "main", place: .both, isCurrent: true)])
        #expect(Situation(try await ada.repository.state()) == .upToDate)
        try ada.write("a", "2"); try await ada.commitAll("Second")
        #expect(Situation(try await ada.repository.state()) == .commitsToPush(1))
        #expect(try await ada.repository.getCommits(from: "origin/main"))
        try await ada.repository.push("main", hasUpstream: true, remote: "origin")
        #expect(Situation(try await ada.repository.state()) == .upToDate)
    }

    @Test func branchesOnTheServerCanBeOpened() async throws {
        let ada = try await TestRepository()
        try ada.write("a", "1"); try await ada.commitAll("First")
        try await ada.createServer()
        try await ada.repository.createBranch("shared")
        try await ada.repository.push("shared", hasUpstream: false, remote: "origin")
        try await ada.repository.switchTo(ada.branch("main"))
        try await ada.repository.deleteBranch("shared")
        try await ada.repository.switchTo(ada.branch("shared", remote: "origin"))
        let state = try await ada.repository.state()
        #expect(state.branch == "shared" && state.upstream == "origin/shared")
    }

    @Test(arguments: [
        ("git@github.com: Permission denied (publickey).", GitFailure.Reason.loginRefused),
        ("fatal: could not read Username for 'https://github.com': terminal prompts disabled", .loginRefused),
        ("Host key verification failed.\nfatal: Could not read from remote repository.", .unknownServer),
        ("ssh: Could not resolve hostname nowhere: nodename nor servname provided", .serverUnreachable),
        (" ! [rejected]        main -> main (fetch first)", .serverIsAhead),
        (" ! [remote rejected] main -> main (protected branch hook declined)", .protectedBranch),
        ("fatal: Unable to create '/x/.git/index.lock': File exists.", .locked),
        ("*** Please tell me who you are.", .unknownPerson),
        ("something new", .other),
    ])
    func failuresAreRecognized(text: String, reason: GitFailure.Reason) {
        #expect(GitFailure.reason(for: text) == reason)
    }
}
