import GitClient
import SwiftUI

/// Everything about Git, in one tab.
struct GitTab: View {
    @Bindable var model: GitModel
    let openFile: (URL) -> Void

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                ProgressView().controlSize(.small)
            case .noRepository:
                NoRepository(model: model)
            case .ready:
                VStack(spacing: 0) {
                    SituationBar(model: model)
                    Divider()
                    if model.state.conflicts.isEmpty {
                        HistoryScreen(model: model, openFile: openFile)
                    } else {
                        ConflictScreen(model: model, openFile: openFile)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(item: $model.mergeRequest) { request in
            MergeSheet(
                source: request.source.name, target: request.target.name, commits: request.preview.commits,
                conflicts: request.preview.conflicts,
                onCancel: { model.mergeRequest = nil }, onMerge: { model.merge(request) })
        }
        .sheet(item: $model.branchRequest) { BranchForm(request: $0, model: model) }
        .sheet(item: $model.form) { form in
            switch form {
            case .person: PersonForm(model: model)
            case .server: ServerForm(model: model)
            }
        }
        .task { await model.checkServer() }
    }
}

private struct HistoryScreen: View {
    let model: GitModel
    let openFile: (URL) -> Void

    var body: some View {
        HSplitView {
            CommitGraph(model: model)
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
            Group {
                if let commit = model.selectedCommit {
                    CommitPanel(commit: commit, model: model)
                } else {
                    ChangesPanel(model: model, openFile: openFile)
                }
            }
            .frame(minWidth: 340, idealWidth: 410, maxWidth: 700, maxHeight: .infinity)
        }
    }
}

private struct NoRepository: View {
    let model: GitModel

    var body: some View {
        ContentUnavailableView {
            Label("No History Yet", systemImage: "clock.arrow.circlepath")
        } description: {
            Text("Keep track of this folder to go back to any version, and to try things out without risk.")
        } actions: {
            Button("Start Keeping History") { model.createRepository() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            if let problem = model.problem {
                Text(problem.headline.title)
                Text(verbatim: problem.headline.details).font(.caption).textSelection(.enabled)
            }
        }
    }
}

// MARK: Forms

/// The shared shape of the small sheets: a question, fields, two buttons.
private struct GitForm<Fields: View>: View {
    let title: LocalizedStringResource
    let explanation: LocalizedStringResource
    let actionTitle: LocalizedStringResource
    let isReady: Bool
    let action: () -> Void
    @ViewBuilder let fields: Fields
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.weight(.semibold))
                Text(explanation)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            fields
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
            HStack {
                Button { dismiss() } label: { Text("Cancel").frame(maxWidth: .infinity) }
                    .keyboardShortcut(.cancelAction)
                Button {
                    dismiss()
                    action()
                } label: { Text(actionTitle).frame(maxWidth: .infinity) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isReady)
            }
            .controlSize(.large)
        }
        .padding(22)
        .frame(width: 420)
    }
}

private struct BranchForm: View {
    let request: GitModel.BranchRequest
    let model: GitModel
    @State private var name = ""

    var body: some View {
        // Spaces are natural to type, but Git doesn't allow them.
        let clean = name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "-")
        let isTaken = model.state.branches.contains { !$0.isRemote && $0.name == clean }
        GitForm(
            title: request.movesCommits ? "Move to a new branch" : "Try something new",
            explanation: explanation, actionTitle: request.movesCommits ? "Move" : "Create Branch",
            isReady: !clean.isEmpty && !isTaken, action: { model.createBranch(named: clean, for: request) }
        ) {
            VStack(alignment: .leading, spacing: 6) {
                TextField("Name, such as dark-mode", text: $name)
                if isTaken { Text("There’s already a branch with this name.").font(.callout).foregroundStyle(.orange) }
            }
        }
    }

    private var explanation: LocalizedStringResource {
        let current = model.state.branch ?? ""
        guard let commit = request.commit else {
            return "A branch is a safe place to break things. \(current) stays as it is until you merge."
        }
        return request.movesCommits
            ? "“\(commit.title)” and everything after it leave \(current) and go to the new branch."
            : "It starts from “\(commit.title)”. \(current) stays as it is."
    }
}

private struct PersonForm: View {
    let model: GitModel
    @State private var name = NSFullUserName()
    @State private var email = ""

    var body: some View {
        GitForm(
            title: "Who’s committing?",
            explanation: "This is written on every commit, on this Mac and wherever you push. You only need to say it once.",
            actionTitle: "Save", isReady: !name.isEmpty && email.contains("@"),
            action: { model.setPerson(name: name, email: email) }
        ) {
            VStack {
                TextField("Name", text: $name)
                TextField("Email", text: $email)
            }
        }
    }
}

private struct ServerForm: View {
    let model: GitModel
    @State private var address = ""

    var body: some View {
        GitForm(
            title: "Connect a server",
            explanation: "On GitHub, create an empty repository and copy its address. For your own server, use the SSH address, such as me@server:project.git.",
            actionTitle: "Connect", isReady: !address.trimmingCharacters(in: .whitespaces).isEmpty,
            action: { model.connect(to: address) }
        ) {
            TextField("Address", text: $address)
        }
    }
}
