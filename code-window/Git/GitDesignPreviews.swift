#if DEBUG
import SwiftUI

/// The Git screens with made-up data, for working on how they look. Nothing
/// here touches a repository.
private struct GitDesign: View {
    @State var selection: String?
    @State var merging = false

    var body: some View {
        VStack(spacing: 0) {
            SituationBar(
                branch: "main",
                situation: GitSituation(
                    mood: .ready, title: "4 commits aren’t on GitHub yet",
                    explanation: "Nobody else can see them until you push. Nothing new to get.",
                    action: "Push 4 Commits"),
                undoTitle: "Undo Merge")
            Divider()
            HStack(spacing: 0) {
                CommitGraph(commits: Sample.commits, headID: "a1", changeCount: Sample.changes.count, selection: $selection)
                Divider()
                Group {
                    if let commit = Sample.commits.first(where: { $0.id == selection }) {
                        CommitPanel(commit: commit)
                    } else {
                        ChangesPanel(files: Sample.changes, branch: "main", excluded: [".env.example"],
                                     opened: "src/Login.tsx", summary: "Show an error when the password is wrong")
                    }
                }
                .frame(width: 410)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private enum Sample {
    static func ago(_ hours: Double) -> Date { Date(timeIntervalSinceNow: -hours * 3600) }

    static let commits: [CommitItem] = all.map { commit in
        var commit = commit
        commit.isOnlyHere = ["a1", "m1", "l1", "l2"].contains(commit.id)
        return commit
    }

    private static let all: [CommitItem] = [
        CommitItem(id: "p3", parents: ["p2"], title: "Remember the chosen theme", author: "Giulia Neri", date: ago(1),
                   labels: [BranchLabel(name: "dark-mode", place: .both)]),
        CommitItem(id: "a1", parents: ["m1"], title: "Move the form into its own file", details: "It was getting long, and the sign-up page needs the same fields.",
                   author: "Patric", date: ago(2), labels: [BranchLabel(name: "main", place: .here, isCurrent: true)], files: changes),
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

    static let changes: [FileChange] = [
        FileChange(path: "src/Login.tsx", kind: .edited, added: 6, removed: 2, chunks: [
            DiffChunk(id: 0, lines: [
                .init(id: 0, kind: .same, number: 18, text: "const result = await signIn(email, password);"),
                .init(id: 1, kind: .removed, number: 19, text: "if (!result.ok) return;"),
                .init(id: 2, kind: .added, number: 19, text: "if (!result.ok) {"),
                .init(id: 3, kind: .added, number: 20, text: "  setError(\"That password isn’t right.\");"),
                .init(id: 4, kind: .added, number: 21, text: "  return;"),
                .init(id: 5, kind: .added, number: 22, text: "}"),
                .init(id: 6, kind: .same, number: 23, text: "navigate(\"/\");"),
            ]),
        ]),
        FileChange(path: "src/ErrorText.tsx", kind: .new, added: 12),
        FileChange(path: "src/styles/form.css", kind: .edited, added: 4, removed: 1),
        FileChange(path: ".env.example", kind: .edited, added: 1),
        FileChange(path: "src/OldForm.tsx", kind: .deleted, removed: 48),
    ]

    static let conflicts: [ConflictItem] = [
        ConflictItem(id: 0, mine: "<h1>Welcome back</h1>\n<p>Sign in to go on.</p>",
                     theirs: "<h1 className=\"title\">Hello again</h1>", choice: .mine),
        ConflictItem(id: 1, mine: "const maxTries = 5;", theirs: "const maxTries = 3;\nconst waitSeconds = 30;"),
    ]
}

#Preview("Git Tab") {
    GitDesign(selection: nil).frame(width: 1040, height: 680)
}

#Preview("A Commit") {
    GitDesign(selection: "a1").frame(width: 1040, height: 680)
}

#Preview("Merge") {
    MergeSheet(source: "dark-mode", target: "main",
               commits: Sample.commits.filter { $0.id.hasPrefix("p") }, conflicts: [])
        .background(Color(nsColor: .windowBackgroundColor))
}

#Preview("Conflicts") {
    ConflictView(file: "src/Login.tsx", mineName: "main", theirsName: "dark-mode", items: Sample.conflicts)
        .frame(width: 900, height: 520)
}

#Preview("Problems") {
    let problems: [GitSituation] = [
        GitSituation(mood: .attention, title: "GitHub has 3 commits you don’t have",
                     explanation: "Get them first, then yours can be pushed. No conflicts expected.",
                     action: "Get and Push", actionSymbol: "arrow.up.arrow.down"),
        GitSituation(mood: .attention, title: "The merge needs your help in 2 files",
                     explanation: "Both branches changed the same lines. Nothing is lost.",
                     action: "Choose What to Keep", actionSymbol: "hand.point.up.left"),
        GitSituation(mood: .attention, title: "You’re looking at an old version",
                     explanation: "New commits here would be hard to find again. Go back, or start a branch.",
                     action: "Back to main", actionSymbol: "arrow.uturn.forward"),
        GitSituation(mood: .attention, title: "GitHub didn’t accept your login",
                     explanation: "Your commits are safe on this Mac. Sign in again and push once more.",
                     action: "Sign In", actionSymbol: "person.badge.key"),
        GitSituation(mood: .calm, title: "Everything is up to date",
                     explanation: "Your work is committed and on GitHub.", action: nil),
    ]
    VStack(spacing: 0) {
        ForEach(problems.indices, id: \.self) { index in
            SituationBar(branch: "main", situation: problems[index], undoTitle: nil)
            Divider()
        }
    }
    .frame(width: 900)
    .background(Color(nsColor: .windowBackgroundColor))
}
#endif
