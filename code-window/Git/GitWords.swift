import GitClient
import SwiftUI

/// "1 commit", "2 commits". Written out, because the system's automatic
/// plurals take "commit" for a verb.
enum Count {
    static func commits(_ count: Int) -> String { count == 1 ? String(localized: "1 commit") : String(localized: "\(count) commits") }
    static func Commits(_ count: Int) -> String { count == 1 ? String(localized: "1 Commit") : String(localized: "\(count) Commits") }
    static func files(_ count: Int) -> String { count == 1 ? String(localized: "1 file") : String(localized: "\(count) files") }
    static func Files(_ count: Int) -> String { count == 1 ? String(localized: "1 File") : String(localized: "\(count) Files") }
}

/// Where things stand, in words, and the one thing worth doing next.
struct GitHeadline {
    enum Mood { case calm, ready, attention }

    var mood: Mood
    var title: LocalizedStringResource
    var explanation: LocalizedStringResource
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
            return GitHeadline(
                mood: .attention, title: count == 1 ? "1 file needs your help" : "\(count) files need your help",
                explanation: "Both sides changed the same lines. Nothing is lost. Choose what to keep below.")
        case .readyToFinish:
            return GitHeadline(
                mood: .attention, title: "Everything is decided",
                explanation: "One last step puts it into the history.",
                actionTitle: "Finish", symbol: "checkmark") { [self] in finishOperation() }
        case .rebasing:
            return GitHeadline(
                mood: .attention, title: "A rebase from the terminal isn’t finished",
                explanation: "Continue it, or stop to go back to how it was.",
                actionTitle: "Continue", symbol: "play") { [self] in continueRebase() }
        case .oldVersion:
            let main = state.branches.first { !$0.isRemote && ["main", "master"].contains($0.name) } ?? state.branches.first { !$0.isRemote }
            return GitHeadline(
                mood: .attention, title: "You’re looking at an old version",
                explanation: "New commits here would be hard to find again. Go back, or start a branch.",
                actionTitle: main.map { "Back to \($0.name)" }, symbol: "arrow.uturn.forward") { [self] in
                    if let main { switchTo(main) }
                }
        case .noCommits:
            return GitHeadline(
                mood: .ready, title: "Ready for your first commit",
                explanation: "Tick the files that belong to the project, and say what it is.")
        case .setAside:
            return GitHeadline(
                mood: .attention, title: "You set changes aside here",
                explanation: "They were put away when you switched to another branch.",
                actionTitle: "Bring Back", symbol: "tray.and.arrow.up") { [self] in bringBack() }
        case .bothHaveCommits(_, let behind):
            return GitHeadline(
                mood: .attention, title: "\(name) has \(Count.commits(behind)) you don’t have",
                explanation: "Get the new work first, then yours can be pushed.",
                actionTitle: "Get and Push", symbol: "arrow.up.arrow.down") { [self] in getCommits(thenPush: true) }
        case .serverHasCommits(let count):
            return GitHeadline(
                mood: .ready, title: count == 1 ? "\(name) has 1 new commit" : "\(name) has \(count) new commits",
                explanation: "Get them to be up to date.",
                actionTitle: "Get \(Count.Commits(count))", symbol: "arrow.down") { [self] in getCommits() }
        case .commitsToPush(let count):
            return GitHeadline(
                mood: .ready, title: count == 1 ? "1 commit isn’t on \(name) yet" : "\(count) commits aren’t on \(name) yet",
                explanation: "Only this Mac has this work until you push.",
                actionTitle: "Push \(Count.Commits(count))", symbol: "arrow.up") { [self] in push() }
        case .newBranchToPush:
            return GitHeadline(
                mood: .ready, title: "This branch is only on this Mac",
                explanation: "Push it to have a copy on \(name), or keep trying things out here.",
                actionTitle: "Push Branch", symbol: "arrow.up") { [self] in push() }
        case .onlyOnThisMac:
            return GitHeadline(
                mood: .calm, title: "Your history is on this Mac",
                explanation: "Connect a server, such as GitHub or your own, to have a copy there.",
                actionTitle: "Connect…", symbol: "link") { [self] in form = .server }
        case .uncommittedChanges(let count):
            return GitHeadline(
                mood: .ready, title: count == 1 ? "1 changed file" : "\(count) changed files",
                explanation: "Commit when it’s worth keeping. Everything else is on \(name).", icon: "pencil")
        case .upToDate:
            return GitHeadline(
                mood: .calm, title: "Everything is up to date",
                explanation: "Your work is committed and on \(name).")
        }
    }
}

/// Something that didn't work: what it means, and a way out.
struct GitProblem {
    var headline: GitHeadline

    private init(
        _ title: LocalizedStringResource, _ explanation: LocalizedStringResource,
        _ actionTitle: LocalizedStringResource? = nil, symbol: String = "arrow.right", details: String = "",
        action: @escaping () -> Void = {}
    ) {
        headline = GitHeadline(
            mood: .attention, title: title, explanation: explanation, actionTitle: actionTitle, symbol: symbol,
            action: action, details: details)
    }

    init(_ failure: GitFailure, model: GitModel) {
        let name = model.serverName
        self = switch failure.reason {
        case .serverIsAhead:
            GitProblem("\(name) has commits you don’t have", "Get them first, then yours can be pushed.",
                       "Get and Push", symbol: "arrow.up.arrow.down") { [weak model] in model?.getCommits(thenPush: true) }
        case .loginRefused:
            GitProblem("\(name) didn’t accept your login",
                       "Your commits are safe on this Mac. In a terminal you can type a password.",
                       "Try in Terminal", symbol: "terminal") { [weak model] in model?.pushInTerminal() }
        case .unknownServer:
            GitProblem("This Mac doesn’t know \(name) yet",
                       "The terminal asks once whether to trust it. Then it works here too.",
                       "Try in Terminal", symbol: "terminal") { [weak model] in model?.pushInTerminal() }
        case .serverUnreachable:
            GitProblem("\(name) can’t be reached", "Check the network or VPN. Your commits are safe on this Mac.")
        case .protectedBranch:
            GitProblem("\(name) doesn’t allow pushing to this branch",
                       "Move your commits to a new branch, and push that one.")
        case .unknownPerson:
            GitProblem("Git doesn’t know your name yet", "It’s written on every commit.",
                       "Enter Name…", symbol: "person") { [weak model] in model?.form = .person }
        case .changesInTheWay(let files):
            GitProblem("Commit your changes first", "They’d be replaced in \(Self.list(files)).",
                       "Show Changes", symbol: "list.bullet") { [weak model] in
                model?.problem = nil
                model?.selection = nil
            }
        case .locked:
            GitProblem("Git is busy with something else", "Wait a moment and try again. If nothing is running, clear it.",
                       "Clear", symbol: "lock.open") { [weak model] in model?.clearOldLock() }
        case .nameTaken: GitProblem("That name is taken", "Choose another one.")
        case .invalidName: GitProblem("That name can’t be used", "Try letters, numbers and dashes, without spaces.")
        case .hookRefused:
            GitProblem("The project’s own check said no", "Nothing was committed. The details say what to fix.")
        case .nothingToCommit: GitProblem("There’s nothing to commit", "The ticked files are the same as before.")
        case .changedSince:
            GitProblem("Something changed since then", "Undoing puts that back too. Redo would bring it all here again.",
                       "Undo Anyway", symbol: "arrow.uturn.backward") { [weak model] in model?.undoLast(force: true) }
        case .other: GitProblem("That didn’t work", "Your files and commits are as they were. The details say why.")
        }
        headline.details = failure.details
    }

    static func redoAnyway(model: GitModel) -> GitProblem {
        GitProblem("Something changed since then", "Redoing replaces it. Undo would bring it all here again.",
                   "Redo Anyway", symbol: "arrow.uturn.forward") { [weak model] in model?.redoLast(force: true) }
    }

    static func inTheWay(_ files: [String], of branch: Branch, model: GitModel) -> GitProblem {
        GitProblem("Your changes would be replaced", "\(branch.name) has another version of \(list(files)). They can wait here until you’re back.",
                   "Set Aside and Switch", symbol: "tray.and.arrow.down") { [weak model] in model?.setAsideAndSwitch(to: branch) }
    }

    static func alreadyPushed(_ commit: CommitItem, model: GitModel) -> GitProblem {
        GitProblem("This is already on \(model.serverName)", "Others may have it, so take it back with a new commit instead.",
                   "Take Back", symbol: "arrow.uturn.backward") { [weak model] in model?.takeBack(commit) }
    }

    static func nothingToMerge(_ source: Branch, _ target: Branch) -> GitProblem {
        var problem = GitProblem("Nothing to merge", "\(target.name) already has everything from \(source.name).")
        problem.headline.mood = .calm
        return problem
    }

    private static func list(_ files: [String]) -> String {
        let names = files.prefix(2).map { ($0 as NSString).lastPathComponent }
        let more = files.count - names.count
        return names.isEmpty ? String(localized: "some files")
            : more > 0 ? names.joined(separator: ", ") + String(localized: " and \(more) more") : names.formatted(.list(type: .and))
    }
}
