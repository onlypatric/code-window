import GitClient
import SwiftUI

/// All files with conflicts: a list, and the choices for the selected one.
struct ConflictScreen: View {
    let model: GitModel
    let openFile: (URL) -> Void
    @State private var selected: FileChange.ID?

    var body: some View {
        let files = model.state.conflicts
        let file = files.first { $0.id == selected } ?? files.first
        HStack(spacing: 0) {
            if files.count > 1 {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(files) { item in
                            Button { selected = item.id } label: {
                                Label { Text(verbatim: item.name).lineLimit(1) } icon: { FileIcon(name: item.name) }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(7)
                                    .background(item.id == file?.id ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(.clear),
                                                in: .rect(cornerRadius: 7))
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .help(Text(verbatim: item.path))
                        }
                    }
                    .padding(10)
                }
                .frame(width: 200)
                Divider()
            }
            if let file {
                ConflictLoader(file: file, isLast: files.count == 1, model: model, openFile: openFile)
                    .id(file.id)
            }
        }
    }
}

/// Reads one file's conflicts, and again after it was edited by hand.
private struct ConflictLoader: View {
    let file: FileChange
    let isLast: Bool
    let model: GitModel
    let openFile: (URL) -> Void
    @State private var conflict: ConflictedFile?

    var body: some View {
        Group {
            if let conflict {
                ConflictView(
                    conflict: conflict, mineName: model.state.branch ?? String(localized: "this version"),
                    theirsName: model.state.incomingName ?? String(localized: "the other version"), isLast: isLast,
                    onDone: { model.resolve($0, thenFinish: isLast && model.state.operation != .rebase) },
                    onEdit: { openFile(model.url(of: file)) },
                    onAccept: { model.acceptAsItIs(file) })
                    // Start over only if the places themselves changed.
                    .id(conflict.places.map { $0.mine + "\0" + $0.theirs })
            } else {
                Color.clear
            }
        }
        .task(id: model.revision) { conflict = await model.conflict(in: file) }
        .disabled(model.activity != nil)
    }
}

/// Choosing what to keep, one place at a time, without any markers in the code.
struct ConflictView: View {
    @State private var conflict: ConflictedFile
    let mineName: String
    let theirsName: String
    /// No other file is waiting after this one.
    let isLast: Bool
    let onDone: (ConflictedFile) -> Void
    let onEdit: () -> Void
    let onAccept: () -> Void

    init(
        conflict: ConflictedFile, mineName: String, theirsName: String, isLast: Bool,
        onDone: @escaping (ConflictedFile) -> Void = { _ in }, onEdit: @escaping () -> Void = {},
        onAccept: @escaping () -> Void = {}
    ) {
        _conflict = State(initialValue: conflict)
        self.mineName = mineName
        self.theirsName = theirsName
        self.isLast = isLast
        self.onDone = onDone
        self.onEdit = onEdit
        self.onAccept = onAccept
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: conflict.path).font(.title3.weight(.semibold))
                    Text(conflict.isWholeFile ? "Click the version of this file you want."
                        : "Both changed the same lines. Click the version you want.")
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer()
                let decided = conflict.places.count { $0.choice != nil }
                ProgressView(value: Double(decided), total: Double(conflict.places.count)) {
                    Text("\(decided) of \(conflict.places.count) decided").font(.callout)
                }
                .frame(width: 150)
            }
            .padding(16)
            Divider()
            ScrollView {
                LazyVStack(spacing: 22) {
                    ForEach($conflict.places) { $place in
                        ConflictCard(place: $place, isWholeFile: conflict.isWholeFile, mineName: mineName, theirsName: theirsName)
                    }
                }
                .padding(16)
            }
            Divider()
            HStack {
                Button("Edit by Hand", action: onEdit)
                if conflict.isWholeFile {
                    Button("Use the File as It Is Now", action: onAccept)
                }
                Spacer()
                Button(isLast ? "Finish" : "Next File") { onDone(conflict) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!conflict.isDecided)
            }
            .controlSize(.large)
            .padding(16)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct ConflictCard: View {
    @Binding var place: ConflictedFile.Place
    let isWholeFile: Bool
    let mineName: String
    let theirsName: String

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VersionButton(name: mineName, code: place.mine, isWholeFile: isWholeFile, color: .accentColor,
                              isChosen: place.choice == .mine || place.choice == .both,
                              isRejected: place.choice == .theirs) { place.choice = .mine }
                VersionButton(name: theirsName, code: place.theirs, isWholeFile: isWholeFile, color: .purple,
                              isChosen: place.choice == .theirs || place.choice == .both,
                              isRejected: place.choice == .mine) { place.choice = .theirs }
            }
            if !isWholeFile {
                Button("Keep Both") { place.choice = .both }
                    .buttonStyle(.link)
            }
        }
        .animation(.snappy(duration: 0.2), value: place.choice)
    }
}

private struct VersionButton: View {
    let name: String
    let code: String
    let isWholeFile: Bool
    let color: Color
    let isChosen: Bool
    let isRejected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch").imageScale(.small)
                    Text("On \(name)").fontWeight(.semibold).lineLimit(1)
                    Spacer()
                    Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                        .imageScale(.large)
                }
                .foregroundStyle(color)
                .font(.callout)
                Group {
                    if isWholeFile {
                        Text(code.isEmpty ? "Keep this version of the file" : "The file was deleted here")
                    } else if code.isEmpty {
                        Text("These lines were removed here").italic().foregroundStyle(.secondary)
                    } else {
                        Text(verbatim: code.trimmingCharacters(in: .newlines))
                            .font(.system(size: 12, design: .monospaced))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(color.opacity(isChosen ? 0.13 : 0.05), in: .rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(color.opacity(isChosen ? 1 : 0.25), lineWidth: isChosen ? 2 : 1)
            }
            .opacity(isRejected ? 0.45 : 1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
