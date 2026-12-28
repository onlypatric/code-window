import SwiftUI

/// One commit from the history: what it did, and what can be done with it.
struct CommitPanel: View {
    let commit: CommitItem
    @State private var opened: FileChange.ID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: commit.title)
                        .font(.title3.weight(.semibold))
                    if !commit.details.isEmpty {
                        Text(verbatim: commit.details)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 7) {
                        PersonBadge(name: commit.author)
                        Text("\(commit.author), \(commit.date, format: .dateTime.day().month(.wide).hour().minute())")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .textSelection(.enabled)
                .padding(.horizontal, 6)

                HStack {
                    Button("Take Back", systemImage: "arrow.uturn.backward") {}
                        .help("Adds a new commit that undoes this one")
                    Button("Branch from Here", systemImage: "arrow.triangle.branch") {}
                    Menu("More", systemImage: "ellipsis") {
                        Button("Look at This Version") {}
                        Button("Copy Onto Current Branch") {}
                        Button("Copy ID") {}
                    }
                    .labelStyle(.iconOnly)
                    .fixedSize()
                }
                .padding(.horizontal, 6)

                VStack(alignment: .leading, spacing: 2) {
                    ForEach(commit.files) { file in
                        FileRow(file: file, isOpen: opened == file.id) {
                            withAnimation(.snappy(duration: 0.2)) { opened = opened == file.id ? nil : file.id }
                        }
                        if opened == file.id { DiffView(chunks: file.chunks) }
                    }
                }
            }
            .padding(12)
        }
    }
}
