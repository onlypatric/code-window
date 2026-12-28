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

                VStack(spacing: 8) {
                    if commit.id != model.state.head {
                        Button { model.goBack(to: commit) } label: {
                            Label("Go Back to This Version", systemImage: "clock.arrow.circlepath")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(model.state.branch == nil)
                        .help("Makes every file the way it was here, as a new commit. Nothing is lost.")
                    }
                    HStack {
                        Button { model.takeBack(commit) } label: {
                            Label("Take Back Only This", systemImage: "arrow.uturn.backward")
                                .frame(maxWidth: .infinity)
                        }
                        .help("Adds a new commit that undoes only this one")
                        Menu("More", systemImage: "ellipsis") { CommitActions(commit: commit, model: model) }
                            .labelStyle(.iconOnly)
                            .fixedSize()
                    }
                }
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
