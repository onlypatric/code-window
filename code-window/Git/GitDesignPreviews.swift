#if DEBUG
import GitClient
import SwiftUI

/// Made-up repositories, for working on how the Git tab looks. Nothing here
/// touches a real one.
private enum Sample {
    static func ago(_ hours: Double) -> Date { Date(timeIntervalSinceNow: -hours * 3600) }

    static var state: RepositoryState {
        var state = RepositoryState()
        state.branch = "main"
        state.head = "a1"
        state.upstream = "origin/main"
        state.ahead = 4
        state.commits = commits
        state.remotes = [Remote(name: "origin", address: "git@github.com:me/app.git")]
        state.changes = [
            FileChange(path: "src/Login.tsx", kind: .edited, added: 6, removed: 2),
            FileChange(path: "src/ErrorText.tsx", kind: .new, added: 12),
            FileChange(path: "src/styles/form.css", kind: .edited, added: 4, removed: 1),
            FileChange(path: ".env.example", kind: .edited, added: 1),
            FileChange(path: "src/OldForm.tsx", kind: .deleted, removed: 48),
        ]
        return state
    }

    static let commits: [CommitItem] = all.map { commit in
        var commit = commit
        commit.isOnlyHere = ["a1", "m1", "l1", "l2"].contains(commit.id)
        return commit
    }

    private static let all: [CommitItem] = [
        CommitItem(id: "p3", parents: ["p2"], title: "Remember the chosen theme", author: "Giulia Neri", date: ago(1),
                   labels: [BranchLabel(name: "dark-mode", place: .both)]),
        CommitItem(id: "a1", parents: ["m1"], title: "Move the form into its own file", details: "It was getting long, and the sign-up page needs the same fields.",
                   author: "Patric", date: ago(2), labels: [BranchLabel(name: "main", place: .here, isCurrent: true)]),
        CommitItem(id: "p2", parents: ["p1"], title: "Dark colors for buttons", author: "Giulia Neri", date: ago(5)),
        CommitItem(id: "m1", parents: ["b2", "l2"], title: "Merge login", author: "Patric", date: ago(6)),
        CommitItem(id: "l2", parents: ["l1"], title: "Check the email address", author: "Patric", date: ago(7),
                   labels: [BranchLabel(name: "login", place: .here)]),
        CommitItem(id: "b2", parents: ["b1"], title: "Fix the page title on phones", author: "Marco Riva", date: ago(20),
                   labels: [BranchLabel(name: "main", place: .online)]),
        CommitItem(id: "p1", parents: ["b1"], title: "Start a dark theme", author: "Giulia Neri", date: ago(26)),
        CommitItem(id: "l1", parents: ["b1"], title: "Add a login page", author: "Patric", date: ago(28)),
        CommitItem(id: "b1", parents: ["b0"], title: "Update packages", author: "Marco Riva", date: ago(50)),
        CommitItem(id: "b0", parents: ["r"], title: "Show the user’s name in the header", author: "Patric", date: ago(75)),
        CommitItem(id: "r", parents: [], title: "First version", author: "Patric", date: ago(120)),
    ]
}

#Preview("Git Tab") {
    let model = GitModel(sample: Sample.state)
    model.summary = "Show an error when the password is wrong"
    return GitTab(model: model, openFile: { _ in }).frame(width: 1040, height: 680)
}

#Preview("A Commit") {
    let model = GitModel(sample: Sample.state)
    model.selection = "a1"
    return GitTab(model: model, openFile: { _ in }).frame(width: 1040, height: 680)
}

#Preview("Merge") {
    MergeSheet(source: "dark-mode", target: "main",
               commits: Sample.commits.filter { $0.id.hasPrefix("p") }, conflicts: [])
        .background(Color(nsColor: .windowBackgroundColor))
}

#Preview("Conflicts") {
    ConflictView(
        conflict: ConflictedFile(path: "src/Login.tsx", places: [
            .init(id: 0, mine: "<h1>Welcome back</h1>\n<p>Sign in to go on.</p>",
                  theirs: "<h1 className=\"title\">Hello again</h1>", choice: .mine),
            .init(id: 1, mine: "const maxTries = 5;", theirs: "const maxTries = 3;\nconst waitSeconds = 30;"),
        ]), mineName: "main", theirsName: "dark-mode", isLast: true)
        .frame(width: 900, height: 520)
}
#endif
