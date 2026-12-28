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

/// The graph, with the selected commit or the changes beside it, or below it
/// where there's little room.
///
/// `HSplitView` isn't used: it reaches under the sidebar, which hid the graph,
/// and it never gets narrower than its parts.
private struct HistoryScreen: View {
    let model: GitModel
    let openFile: (URL) -> Void

    @AppStorage("gitDetailWidth") private var detailWidth = 410.0
    /// The width when a drag of the divider began.
    @State private var startWidth: Double?

    private static let graphMinimum: CGFloat = 320
    private static let detailRange: ClosedRange<CGFloat> = 340...700

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let isWide = size.width >= Self.graphMinimum + Self.detailRange.lowerBound + 1
            let width = min(max(detailWidth, Self.detailRange.lowerBound), Self.detailRange.upperBound, size.width - Self.graphMinimum - 1)
            // One layout that changes direction keeps the scroll position and
            // a half-written message.
            let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                CommitGraph(model: model, width: isWide ? size.width - width - 1 : size.width)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                divider(isWide: isWide, width: width)
                detail
                    .frame(width: isWide ? width : size.width, height: isWide ? size.height : (size.height * 0.55).rounded())
            }
            .frame(width: size.width, height: size.height)
        }
    }

    @ViewBuilder private var detail: some View {
        if let commit = model.selectedCommit {
            CommitPanel(commit: commit, model: model)
        } else {
            ChangesPanel(model: model, openFile: openFile)
        }
    }

    private func divider(isWide: Bool, width: CGFloat) -> some View {
        Rectangle()
            .fill(.separator)
            .frame(width: isWide ? 1 : nil, height: isWide ? nil : 1)
            .overlay {
                // Wider to the pointer than to the eye.
                Color.clear
                    .frame(width: 9)
                    .contentShape(.rect)
                    .pointerStyle(.columnResize)
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let start = startWidth ?? width
                                startWidth = start
                                detailWidth = min(max(start - value.translation.width, Self.detailRange.lowerBound), Self.detailRange.upperBound)
                            }
                            .onEnded { _ in startWidth = nil })
                    .allowsHitTesting(isWide)
            }
            .zIndex(1)
    }
}

private struct NoRepository: View {
    let model: GitModel

    var body: some View {
        ContentUnavailableView {
            Label("No Git Repository", systemImage: "arrow.triangle.branch")
        } actions: {
            Button("Create Repository") { model.createRepository() }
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
    var explanation: LocalizedStringResource?
    let actionTitle: LocalizedStringResource
    let isReady: Bool
    let action: () -> Void
    @ViewBuilder let fields: Fields
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.weight(.semibold))
                if let explanation {
                    Text(explanation)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
            title: request.movesCommits ? "Move to New Branch" : "New Branch",
            explanation: explanation, actionTitle: request.movesCommits ? "Move" : "Create",
            isReady: !clean.isEmpty && !isTaken, action: { model.createBranch(named: clean, for: request) }
        ) {
            VStack(alignment: .leading, spacing: 6) {
                TextField("Name", text: $name)
                if isTaken { Text("Name already used").font(.callout).foregroundStyle(.orange) }
            }
        }
    }

    private var explanation: LocalizedStringResource {
        guard let commit = request.commit else { return "From \(model.state.branch ?? "")" }
        return request.movesCommits ? "Moves “\(commit.title)” and all newer commits" : "From “\(commit.title)”"
    }
}

private struct PersonForm: View {
    let model: GitModel
    @State private var name = NSFullUserName()
    @State private var email = ""

    var body: some View {
        GitForm(
            title: "Name and Email", explanation: "Shown on your commits",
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
            title: "Add Server", explanation: "For example git@github.com:name/project.git",
            actionTitle: "Add", isReady: !address.trimmingCharacters(in: .whitespaces).isEmpty,
            action: { model.connect(to: address) }
        ) {
            TextField("Address", text: $address)
        }
    }
}
