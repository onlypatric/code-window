import GitClient
import SwiftUI

/// Uncommitted work: choose what goes in, say what it is, commit.
struct ChangesPanel: View {
    @Bindable var model: GitModel
    let openFile: (URL) -> Void
    @State private var opened: FileChange.ID?

    var body: some View {
        VStack(spacing: 0) {
            if model.state.changes.isEmpty {
                ContentUnavailableView {
                    Label("Nothing to Commit", systemImage: "checkmark.circle")
                } description: {
                    Text("Changes you make to files show up here.")
                }
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .top) {
                            PanelHeading(title: "Your changes", subtitle: "Tick what belongs in this commit.")
                            Spacer()
                            let isAll = model.includedFiles.count == model.state.changes.count
                            Button(isAll ? "None" : "All") { model.setAllIncluded(!isAll) }
                                .buttonStyle(.link)
                        }
                        ForEach(model.state.changes) { file in
                            FileRow(file: file, isIncluded: model.isIncluded(file), isOpen: opened == file.id) {
                                withAnimation(.snappy(duration: 0.2)) { opened = opened == file.id ? nil : file.id }
                            }
                            .contextMenu {
                                Button("Open File") { openFile(model.url(of: file)) }
                                    .disabled(file.kind == .deleted)
                                Button("Discard Changes", role: .destructive) { model.discard([file]) }
                            }
                            if opened == file.id {
                                DiffSection(file: file, commit: nil, model: model)
                                    .padding(.bottom, 8)
                            }
                        }
                    }
                    .padding(12)
                }
                Divider()
                CommitComposer(model: model)
            }
        }
    }
}

private struct CommitComposer: View {
    @Bindable var model: GitModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("What did you do?", text: $model.summary)
                .textFieldStyle(.plain)
                .font(.body.weight(.medium))
            TextField("Why, if it isn’t obvious (optional)", text: $model.details, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.callout)
                .lineLimit(2...5)
            Button { model.commit() } label: {
                Text("Commit ^[\(model.includedFiles.count) File](inflect: true) to \(model.state.branch ?? "")")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!model.canCommit || model.state.branch == nil)
        }
        .padding(12)
        .background(.fill.quinary, in: .rect(cornerRadius: 14))
        .padding(12)
        .confirmationDialog(
            "Commit \(model.riskyFiles.map(\.name).formatted(.list(type: .and)))?",
            isPresented: Binding { !model.riskyFiles.isEmpty } set: { if !$0 { model.riskyFiles = [] } }
        ) {
            Button("Leave Out") { model.leaveOutRisky() }
            Button("Commit Anyway", role: .destructive) { model.commit(evenIfRisky: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Files like this often hold passwords, or are too big for a server. Once pushed, they’re hard to remove.")
        }
    }
}

struct PanelHeading: View {
    let title: LocalizedStringResource
    let subtitle: LocalizedStringResource

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title3.weight(.semibold))
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 8)
    }
}

/// A changed file. Without `isIncluded` there's no checkbox.
struct FileRow: View {
    let file: FileChange
    var isIncluded: Binding<Bool>?
    let isOpen: Bool
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let isIncluded {
                Toggle("Include \(file.name)", isOn: isIncluded)
                    .toggleStyle(.checkbox)
                    .labelsHidden()
            }
            Button(action: onOpen) {
                HStack(spacing: 7) {
                    FileIcon(name: file.name)
                    Text(verbatim: file.name)
                        .strikethrough(file.kind == .deleted)
                        .layoutPriority(1)
                    Text(verbatim: file.folder)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .truncationMode(.head)
                    Spacer(minLength: 6)
                    if file.kind == .new || file.kind == .deleted {
                        Text(file.kind == .new ? "New" : "Deleted")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(file.kind == .new ? GitStyle.added : GitStyle.removed)
                            .fixedSize()
                    }
                    ChangeCount(added: file.added, removed: file.removed)
                        .fixedSize()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .lineLimit(1)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(isOpen ? AnyShapeStyle(.fill.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
        .opacity(isIncluded?.wrappedValue == false ? 0.55 : 1)
    }
}

/// Reads what changed in a file, and again whenever the file changes.
struct DiffSection: View {
    let file: FileChange
    /// Nil for uncommitted changes.
    let commit: CommitItem?
    let model: GitModel
    @State private var diff: FileDiff?

    private struct Key: Equatable {
        let file: FileChange
        let commit: String?
        let revision: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let diff {
                if diff.chunks.isEmpty {
                    Text(diff.isBinary ? "Not a text file" : "Empty file")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(diff.chunks) { chunk in
                    // With a single chunk, the file's own checkbox is enough.
                    ChunkView(chunk: chunk, isIncluded: commit == nil && diff.chunks.count > 1 ? model.isIncluded(chunk, of: file) : nil)
                }
            }
        }
        .padding(.leading, commit == nil ? 26 : 4)
        .task(id: Key(file: file, commit: commit?.id, revision: commit == nil ? model.revision : 0)) {
            if let new = await model.diff(of: file, in: commit), new != diff { diff = new }
        }
    }
}

/// One stretch of changed lines.
struct ChunkView: View {
    let chunk: FileDiff.Chunk
    var isIncluded: Binding<Bool>?
    @State private var showsAll = false
    private static let limit = 200

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(showsAll ? chunk.lines : Array(chunk.lines.prefix(Self.limit))) { DiffLineView(line: $0) }
            if !showsAll, chunk.lines.count > Self.limit {
                Button("Show ^[\(chunk.lines.count - Self.limit) More Line](inflect: true)") { showsAll = true }
                    .buttonStyle(.link)
                    .padding(8)
            }
        }
        .padding(.vertical, 4)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(.rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.separator) }
        .opacity(isIncluded?.wrappedValue == false ? 0.45 : 1)
        .overlay(alignment: .topTrailing) {
            if let isIncluded {
                Toggle("Include this part", isOn: isIncluded)
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .help("Include this part in the commit")
                    .padding(6)
            }
        }
    }
}

private struct DiffLineView: View {
    let line: FileDiff.Line

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: String(line.number))
                .foregroundStyle(.tertiary)
                .frame(minWidth: 26, alignment: .trailing)
            // The sign says it too, not only the color.
            Text(verbatim: line.kind == .added ? "+" : line.kind == .removed ? "−" : " ")
                .foregroundStyle(color)
            Text(verbatim: line.text.replacingOccurrences(of: "\t", with: "    "))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(Text(verbatim: line.text))
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(.horizontal, 4)
        .padding(.vertical, 1.5)
        .background(color.opacity(line.kind == .same ? 0 : 0.13))
    }

    private var color: Color {
        switch line.kind {
        case .same: .clear
        case .added: GitStyle.added
        case .removed: GitStyle.removed
        }
    }
}
