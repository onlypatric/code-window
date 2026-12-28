import GitClient
import SwiftUI

/// "1 commit", "2 commits". Written out, because the system's automatic
/// plurals take "commit" for a verb.
enum Count {
    static func commits(_ count: Int) -> String { count == 1 ? String(localized: "1 commit") : String(localized: "\(count) commits") }
    static func files(_ count: Int) -> String { count == 1 ? String(localized: "1 file") : String(localized: "\(count) files") }
    static func Files(_ count: Int) -> String { count == 1 ? String(localized: "1 File") : String(localized: "\(count) Files") }
}

/// Where things stand, and the next step. Short and plain: a few words, and
/// buttons that name the action.
struct GitHeadline {
    enum Mood { case calm, ready, attention }

    var mood: Mood
    var title: LocalizedStringResource
    /// Only where the title alone isn't enough.
    var explanation: LocalizedStringResource?
    var actionTitle: LocalizedStringResource?
    var symbol = "arrow.right"
    /// Replaces the mood's own symbol.
    var icon: String?
    var action: () -> Void = {}
    /// What Git itself said, if this is about a failure.
    var details = ""
}

extension GitModel {
    var headline: GitHeadline {
        let name = serverName
        switch Situation(state) {
        case .conflicts(let count):
            return GitHeadline(mood: .attention, title: "Conflicts in \(Count.files(count))")
        case .readyToFinish(let operation):
            return GitHeadline(
                mood: .attention, title: "Conflicts resolved",
                actionTitle: operation == .merge ? "Finish Merge" : "Finish", symbol: "checkmark") { [self] in finishOperation() }
        case .rebasing:
            return GitHeadline(
                mood: .attention, title: "Rebase in progress",
                actionTitle: "Continue Rebase", symbol: "play") { [self] in continueRebase() }
        case .oldVersion:
            let main = state.branches.first { !$0.isRemote && ["main", "master"].contains($0.name) } ?? state.branches.first { !$0.isRemote }
            return GitHeadline(
                mood: .attention, title: "Not on a branch", explanation: "Switch to a branch before you commit.",
                actionTitle: main.map { "Switch to \($0.name)" }, symbol: "arrow.triangle.branch") { [self] in
                    if let main { switchTo(main) }
                }
        case .noCommits:
            return GitHeadline(mood: .ready, title: "No commits yet", icon: "pencil")
        case .setAside:
            return GitHeadline(
                mood: .attention, title: "Stashed changes",
                actionTitle: "Restore Changes", symbol: "tray.and.arrow.up") { [self] in bringBack() }
        case .bothHaveCommits(let ahead, let behind):
            return GitHeadline(
                mood: .attention, title: "\(Count.commits(behind)) to pull, \(ahead) to push",
                actionTitle: "Pull and Push", symbol: "arrow.up.arrow.down") { [self] in pull(thenPush: true) }
        case .serverHasCommits(let count):
            return GitHeadline(
                mood: .ready, title: "\(Count.commits(count)) to pull",
                actionTitle: "Pull from \(name)", symbol: "arrow.down") { [self] in pull() }
        case .commitsToPush(let count):
            return GitHeadline(
                mood: .ready, title: "\(Count.commits(count)) to push",
                actionTitle: "Push to \(name)", symbol: "arrow.up") { [self] in push() }
        case .newBranchToPush:
            return GitHeadline(
                mood: .ready, title: "Branch not pushed",
                actionTitle: "Push to \(name)", symbol: "arrow.up") { [self] in push() }
        case .onlyOnThisMac:
            return GitHeadline(
                mood: .calm, title: state.changes.isEmpty ? "Everything committed" : "Uncommitted changes",
                actionTitle: "Add Server…", symbol: "plus", icon: state.changes.isEmpty ? nil : "pencil") { [self] in form = .server }
        case .uncommittedChanges:
            return GitHeadline(mood: .ready, title: "Uncommitted changes", icon: "pencil")
        case .upToDate:
            return GitHeadline(mood: .calm, title: "Up to date")
        }
    }
}

/// Something that didn't work, and a way out.
struct GitProblem {
    var headline: GitHeadline

    private init(
        _ title: LocalizedStringResource, _ explanation: LocalizedStringResource? = nil,
        action actionTitle: LocalizedStringResource? = nil, symbol: String = "arrow.right",
        perform: @escaping () -> Void = {}
    ) {
        headline = GitHeadline(
            mood: .attention, title: title, explanation: explanation, actionTitle: actionTitle, symbol: symbol, action: perform)
    }

    init(_ failure: GitFailure, model: GitModel) {
        let name = model.serverName
        self = switch failure.reason {
        case .serverIsAhead:
            GitProblem("Pull before you push", action: "Pull and Push", symbol: "arrow.up.arrow.down") { [weak model] in
                model?.pull(thenPush: true)
            }
        case .loginRefused:
            GitProblem("\(name) refused the login", action: "Push in Terminal", symbol: "terminal") { [weak model] in model?.pushInTerminal() }
        case .unknownServer:
            GitProblem("Unknown server: \(name)", "Confirm it once in the terminal.",
                       action: "Push in Terminal", symbol: "terminal") { [weak model] in model?.pushInTerminal() }
        case .serverUnreachable: GitProblem("Can’t connect to \(name)")
        case .protectedBranch: GitProblem("This branch is protected", "Push to another branch.")
        case .unknownPerson:
            GitProblem("Name and email missing", action: "Add…", symbol: "person") { [weak model] in model?.form = .person }
        case .changesInTheWay(let files):
            GitProblem("Commit your changes first", "\(Self.list(files))", action: "Show Changes", symbol: "list.bullet") { [weak model] in
                model?.problem = nil
                model?.selection = nil
            }
        case .locked:
            GitProblem("Git is busy", "Another Git command is running.", action: "Unlock", symbol: "lock.open") { [weak model] in
                model?.clearOldLock()
            }
        case .nameTaken: GitProblem("Name already used")
        case .invalidName: GitProblem("Invalid name", "Use letters, numbers and dashes.")
        case .hookRefused: GitProblem("Commit refused by a project check")
        case .nothingToCommit: GitProblem("Nothing to commit")
        case .changedSince:
            GitProblem("Files changed since then", action: "Undo Anyway", symbol: "arrow.uturn.backward") { [weak model] in
                model?.undoLast(force: true)
            }
        case .other: GitProblem("Git error")
        }
        headline.details = failure.details
    }

    static func redoAnyway(model: GitModel) -> GitProblem {
        GitProblem("Files changed since then", action: "Redo Anyway", symbol: "arrow.uturn.forward") { [weak model] in
            model?.redoLast(force: true)
        }
    }

    static func inTheWay(_ files: [String], of branch: Branch, model: GitModel) -> GitProblem {
        GitProblem("Uncommitted changes", "\(list(files))", action: "Stash and Switch", symbol: "tray.and.arrow.down") { [weak model] in
            model?.setAsideAndSwitch(to: branch)
        }
    }

    static func alreadyPushed(_ commit: CommitItem, model: GitModel) -> GitProblem {
        GitProblem("Already pushed", "Revert adds a new commit instead.", action: "Revert Commit", symbol: "arrow.uturn.backward") { [weak model] in
            model?.takeBack(commit)
        }
    }

    static func nothingToMerge(_ source: Branch, _ target: Branch) -> GitProblem {
        var problem = GitProblem("\(source.name) is already merged into \(target.name)")
        problem.headline.mood = .calm
        return problem
    }

    private static func list(_ files: [String]) -> String {
        let names = files.prefix(3).map { ($0 as NSString).lastPathComponent }
        return names.joined(separator: ", ") + (files.count > names.count ? "…" : "")
    }
}
