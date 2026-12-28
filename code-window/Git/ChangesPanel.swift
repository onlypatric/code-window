import SwiftUI

/// Uncommitted work: choose what goes in, say what it is, commit.
struct ChangesPanel: View {
    let files: [FileChange]
    let branch: String
    @State private var excluded: Set<FileChange.ID>
    @State private var opened: FileChange.ID?
    @State private var summary: String
    @State private var details = ""

    init(files: [FileChange], branch: String, excluded: Set<String> = [], opened: String? = nil, summary: String = "") {
        self.files = files
        self.branch = branch
        _excluded = State(initialValue: excluded)
        _opened = State(initialValue: opened)
        _summary = State(initialValue: summary)
    }

    private var includedCount: Int { files.count - excluded.count }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    PanelHeading(title: "Your changes", subtitle: "Tick what belongs in this commit.")
                    ForEach(files) { file in
                        FileRow(file: file, isIncluded: isIncluded(file), isOpen: opened == file.id) {
                            withAnimation(.snappy(duration: 0.2)) { opened = opened == file.id ? nil : file.id }
                        }
                        if opened == file.id {
                            DiffView(chunks: file.chunks)
                                .padding(.bottom, 8)
                        }
                    }
                }
                .padding(12)
            }
            Divider()
            composer
        }
    }

    private func isIncluded(_ file: FileChange) -> Binding<Bool> {
        Binding { !excluded.contains(file.id) } set: { isOn in
            if isOn { excluded.remove(file.id) } else { excluded.insert(file.id) }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("What did you do?", text: $summary)
                .textFieldStyle(.plain)
                .font(.body.weight(.medium))
            TextField("Why, if it isn’t obvious (optional)", text: $details, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.callout)
                .lineLimit(2...5)
            Button {} label: {
                Text("Commit \(includedCount) Files to \(branch)")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(summary.isEmpty || includedCount == 0)
        }
        .padding(12)
        .background(.fill.quinary, in: .rect(cornerRadius: 14))
        .padding(12)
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
                    Text(verbatim: file.folder)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .truncationMode(.head)
                    Spacer(minLength: 6)
                    if file.kind == .new || file.kind == .deleted {
                        Text(file.kind == .new ? "New" : "Deleted")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(file.kind == .new ? GitStyle.added : GitStyle.removed)
                    }
                    ChangeCount(added: file.added, removed: file.removed)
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

/// What changed inside a file.
struct DiffView: View {
    let chunks: [DiffChunk]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(chunks) { chunk in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(chunk.lines) { DiffLineView(line: $0) }
                }
                .padding(.vertical, 4)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(.rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.separator) }
            }
        }
        .padding(.leading, 26)
    }
}

private struct DiffLineView: View {
    let line: DiffChunk.Line

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: String(line.number))
                .foregroundStyle(.tertiary)
                .frame(width: 26, alignment: .trailing)
            // The sign says it too, not only the color.
            Text(verbatim: line.kind == .added ? "+" : line.kind == .removed ? "−" : " ")
                .foregroundStyle(color)
            Text(verbatim: line.text)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 11, design: .monospaced))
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
