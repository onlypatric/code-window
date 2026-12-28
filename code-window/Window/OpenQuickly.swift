import SwiftUI
import Workspace

/// Finds a file by typing a few letters of its name.
struct OpenQuickly: View {
    let model: WindowModel
    let folder: URL

    @State private var query = ""
    @State private var index: FileIndex?
    @State private var matches: [FileIndex.Match] = []
    @State private var selection = 0
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Open Quickly", text: $query)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit { openSelected() }
                    .onKeyPress(.downArrow) { move(1) }
                    .onKeyPress(.upArrow) { move(-1) }
                    .onKeyPress(.escape) { close(); return .handled }
            }
            .font(.title2)
            .padding(14)

            if !matches.isEmpty {
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(matches, id: \.path) { match in
                                MatchRow(path: match.path, isSelected: isSelected(match))
                                    .onTapGesture { open(match) }
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 320)
                    .fixedSize(horizontal: false, vertical: true)
                    .onChange(of: selection) { _, new in
                        if matches.indices.contains(new) { proxy.scrollTo(matches[new].path) }
                    }
                }
            } else if !query.isEmpty, index != nil {
                Divider()
                Text("No Matches")
                    .foregroundStyle(.secondary)
                    .padding(14)
            }
        }
        .frame(width: 560)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .shadow(color: .black.opacity(0.2), radius: 20, y: 8)
        .onAppear { isFocused = true }
        .onChange(of: isFocused) { old, new in
            if old, !new { close() }
        }
        .task { index = await Self.prepare(await model.filePaths()) }
        .task(id: SearchID(query: query, isReady: index != nil)) {
            guard let index else { return }
            let found = await Self.search(query, in: index)
            guard !Task.isCancelled else { return }
            matches = found
            selection = 0
        }
    }

    private struct SearchID: Equatable {
        let query: String
        let isReady: Bool
    }

    @concurrent
    private nonisolated static func prepare(_ paths: [String]) async -> FileIndex { FileIndex(paths: paths) }

    @concurrent
    private nonisolated static func search(_ query: String, in index: FileIndex) async -> [FileIndex.Match] {
        index.matches(for: query)
    }

    private func isSelected(_ match: FileIndex.Match) -> Bool {
        matches.indices.contains(selection) && matches[selection] == match
    }

    private func move(_ offset: Int) -> KeyPress.Result {
        if !matches.isEmpty { selection = min(max(selection + offset, 0), matches.count - 1) }
        return .handled
    }

    private func openSelected() {
        if matches.indices.contains(selection) { open(matches[selection]) }
    }

    private func open(_ match: FileIndex.Match) {
        close()
        model.open(folder.appending(path: match.path, directoryHint: .notDirectory))
    }

    private func close() { model.isOpenQuicklyVisible = false }
}

private struct MatchRow: View {
    let path: String
    let isSelected: Bool

    var body: some View {
        let name = (path as NSString).lastPathComponent
        let folder = (path as NSString).deletingLastPathComponent
        HStack(spacing: 8) {
            FileIcon(name: name)
            Text(verbatim: name)
            Text(verbatim: folder)
                .foregroundStyle(.secondary)
                .truncationMode(.head)
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(isSelected ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 10))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
