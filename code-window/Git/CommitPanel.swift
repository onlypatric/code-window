import GitClient
import SwiftUI

/// One commit from the history: what it did, and what can be done with it.
struct CommitPanel: View {
    let commit: CommitItem
    let model: GitModel
    @State private var files: [FileChange] = []
    @State private var opened: FileChange.ID?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: commit.title)
                        .font(.title3.weight(.semibold))
                    if !commit.details.isEmpty {
                        Text(verbatim: commit.details)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 7) {
                        PersonBadge(name: commit.author)
                        Text("\(commit.author), \(commit.date, format: .dateTime.day().month(.wide).year().hour().minute())")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .textSelection(.enabled)
                .padding(.horizontal, 6)

                CommitButtons(commit: commit, model: model)
                .controlSize(.large)
                .disabled(model.activity != nil || model.state.operation != nil)
                .padding(.horizontal, 6)
                .padding(.vertical, 12)

                ForEach(files) { file in
                    FileRow(file: file, isOpen: opened == file.id) {
                        withAnimation(.snappy(duration: 0.2)) { opened = opened == file.id ? nil : file.id }
                    }
                    if opened == file.id { DiffSection(file: file, commit: commit, model: model) }
                }
            }
            .padding(12)
        }
        .task(id: commit.id) { files = await model.files(in: commit) }
    }
}

/// The things worth doing with a commit. Which ones depends on whether it's
/// part of the branch you're on.
private struct CommitButtons: View {
    let commit: CommitItem
    let model: GitModel

    var body: some View {
        VStack(spacing: 8) {
            if commit.id == model.state.head, let branch = model.state.branch {
                Label("You’re working here, on \(branch)", systemImage: "location.fill")
                    .font(.callout)
                    .foregroundStyle(.tint)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let home = model.home(of: commit) {
                Button { model.switchTo(home) } label: {
                    Label("Work on \(home.name)", systemImage: "arrow.right.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .help("Your files change to the ones on this branch. New commits go there.")
                if let current = model.currentBranch, !model.ownHistory.contains(commit.id) {
                    Button { model.askToMerge(home, into: current) } label: {
                        Label("Merge Into \(current.name)…", systemImage: "arrow.triangle.merge")
                            .frame(maxWidth: .infinity)
                    }
                    .help("Shows what would happen first")
                }
            }
            let isOwn = model.ownHistory.contains(commit.id)
            if isOwn, commit.id != model.state.head {
                Button { model.goBack(to: commit) } label: {
                    Label("Go Back to This Version", systemImage: "clock.arrow.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .disabled(model.state.branch == nil)
                .help("Makes every file the way it was here, as a new commit. Nothing is lost.")
            }
            HStack {
                if isOwn {
                    Button { model.takeBack(commit) } label: {
                        Label("Take Back Only This", systemImage: "arrow.uturn.backward")
                            .frame(maxWidth: .infinity)
                    }
                    .help("Adds a new commit that undoes only this one")
                } else {
                    Spacer()
                }
                Menu("More", systemImage: "ellipsis") { CommitActions(commit: commit, model: model) }
                    .labelStyle(.iconOnly)
                    .fixedSize()
            }
        }
        .lineLimit(1)
    }
}
