import LanguageClient
import SwiftUI
import Workspace

/// Finds files, symbols and lines by typing a few letters.
///
/// A plain text finds files and the project's symbols, `@` the symbols of the
/// current file, and `:` a line.
struct OpenQuickly: View {
    let model: WindowModel
    let folder: URL

    @State private var query: String
    @State private var caret: TextSelection?
    @State private var index: FileIndex?
    @State private var files: [FileIndex.Match] = []
    @State private var symbols: [Symbol] = []
    /// The symbols of the current file, read once.
    @State private var ownSymbols: [Symbol]?
    @State private var selection = 0
    /// For a query starting with `~`.
    @State private var related: [ProjectNavigation.Related] = []
    @FocusState private var isFocused: Bool

    init(model: WindowModel, folder: URL) {
        self.model = model
        self.folder = folder
        _query = State(initialValue: model.openQuicklyText)
    }

    private enum Item: Identifiable {
        case file(String)
        case symbol(Symbol)
        case line(Int)
        case related(ProjectNavigation.Related)

        var id: String {
            switch self {
            case .file(let path): "file " + path
            case .symbol(let symbol): "symbol " + symbol.id
            case .line(let line): "line \(line)"
            case .related(let file): "related " + file.path
            }
        }
    }

    private var items: [Item] {
        if query.hasPrefix(":") { return Int(query.dropFirst()).map { [.line(max(1, $0))] } ?? [] }
        if query.hasPrefix("@") { return symbols.map { .symbol($0) } }
        if query.hasPrefix("~") {
            let text = query.dropFirst().lowercased()
            return related.filter { text.isEmpty || $0.path.lowercased().contains(text) || $0.role.rawValue.lowercased().contains(text) }.map { .related($0) }
        }
        // With nothing typed, the files you were just in; Return goes back.
        if query.isEmpty {
            return model.recentFiles.filter { $0 != model.selectedDocument?.url && $0.isInside(folder) }
                .map { .file(model.relativePath(of: $0)) }
        }
        // A few files first, so symbols are in view too.
        let first = files.prefix(6).map { Item.file($0.path) }, rest = files.dropFirst(6).map { Item.file($0.path) }
        return first + symbols.map { .symbol($0) } + rest
    }

    var body: some View {
        let items = items
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("File or symbol", text: $query, selection: $caret)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit { if items.indices.contains(selection) { open(items[selection]) } }
                    .onKeyPress(.downArrow) { move(1, in: items.count) }
                    .onKeyPress(.upArrow) { move(-1, in: items.count) }
                    .onKeyPress(.escape) { close(); return .handled }
            }
            .font(.title2)
            .padding(14)

            if !items.isEmpty {
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { position, item in
                                row(item, isSelected: position == selection)
                                    .onTapGesture { open(item) }
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 360)
                    .fixedSize(horizontal: false, vertical: true)
                    .onChange(of: selection) { _, new in if items.indices.contains(new) { proxy.scrollTo(items[new].id) } }
                }
            } else if query.count > 1, index != nil {
                Divider()
                Text("No Matches")
                    .foregroundStyle(.secondary)
                    .padding(14)
            }
        }
        .frame(width: 600)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .shadow(color: .black.opacity(0.2), radius: 20, y: 8)
        .onAppear { isFocused = true }
        .onChange(of: isFocused) { old, new in
            if old, !new { close() }
            // Focusing selects everything, and typing would then replace a starting @ or :.
            if new { caret = TextSelection(insertionPoint: query.endIndex) }
        }
        .task { index = await Self.prepare(await model.filePaths()) }
        .task { if query.hasPrefix("~") { related = await model.relatedFiles() } }
        .task(id: SearchID(query: query, isReady: index != nil)) { await findFiles() }
        .task(id: query) { await findSymbols() }
        .onChange(of: query) { selection = 0 }
    }

    private struct SearchID: Equatable {
        let query: String
        let isReady: Bool
    }

    @ViewBuilder
    private func row(_ item: Item, isSelected: Bool) -> some View {
        switch item {
        case .file(let path):
            ItemRow(name: (path as NSString).lastPathComponent, detail: (path as NSString).deletingLastPathComponent, isSelected: isSelected) {
                FileIcon(name: path)
            }
        case .symbol(let symbol):
            ItemRow(name: symbol.name, detail: detail(of: symbol), indent: query.hasPrefix("@") && query.count == 1 ? symbol.depth : 0, isSelected: isSelected) {
                SymbolIcon(symbolKind: symbol.kind)
            }
        case .related(let file):
            let folder = (file.path as NSString).deletingLastPathComponent
            ItemRow(name: (file.path as NSString).lastPathComponent, detail: "\(file.role.rawValue) · \(folder)", isSelected: isSelected) {
                FileIcon(name: file.path)
            }
        case .line(let line):
            ItemRow(name: String(localized: "Line \(line)"), detail: model.selected?.name ?? "", isSelected: isSelected) {
                Image(systemName: "arrow.right.to.line").foregroundStyle(.secondary)
            }
        }
    }

    private func detail(of symbol: Symbol) -> String {
        guard let url = symbol.url else { return "\(symbol.range.start.line + 1)" }
        let path = url.isInside(folder) ? String(url.plainPath.dropFirst(folder.plainPath.count + 1)) : url.lastPathComponent
        return "\(path):\(symbol.range.start.line + 1)"
    }

    // MARK: Finding

    private func findFiles() async {
        guard let index, !query.hasPrefix("@"), !query.hasPrefix(":"), !query.hasPrefix("~") else { return files = [] }
        // `page.tsx:12` is a file and a line.
        let found = await Self.search(FileReference.splitLine(from: query).name, in: index)
        if !Task.isCancelled { files = found }
    }

    private func findSymbols() async {
        if query.hasPrefix(":") || query.hasPrefix("~") { return symbols = [] }
        if query.hasPrefix("@") {
            if ownSymbols == nil, let document = model.selectedDocument { ownSymbols = await model.intelligence?.symbols(in: document) ?? [] }
            let text = query.dropFirst().lowercased()
            symbols = (ownSymbols ?? []).filter { text.isEmpty || $0.name.lowercased().contains(text) }
            return
        }
        // One letter would find half of the project.
        guard query.count > 1, FileReference.splitLine(from: query).line == nil else { return symbols = [] }
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled, let found = await model.intelligence?.symbols(named: query), !Task.isCancelled else { return }
        let text = query.lowercased()
        // The project's own symbols, with the closest names first.
        symbols = Array(found.filter { $0.url?.isInside(folder) == true && $0.url?.pathComponents.contains("node_modules") != true }
            .sorted { rank($0.name, text) < rank($1.name, text) }.prefix(40))
    }

    private func rank(_ name: String, _ text: String) -> (Int, Int, String) {
        let lower = name.lowercased()
        return (lower == text ? 0 : lower.hasPrefix(text) ? 1 : lower.contains(text) ? 2 : 3, name.count, name)
    }

    @concurrent
    private nonisolated static func prepare(_ paths: [String]) async -> FileIndex { FileIndex(paths: paths) }

    @concurrent
    private nonisolated static func search(_ query: String, in index: FileIndex) async -> [FileIndex.Match] {
        index.matches(for: query)
    }

    // MARK: Choosing

    private func move(_ offset: Int, in count: Int) -> KeyPress.Result {
        if count > 0 { selection = min(max(selection + offset, 0), count - 1) }
        return .handled
    }

    private func open(_ item: Item) {
        close()
        switch item {
        case .file(let path):
            if let line = FileReference.splitLine(from: query).line {
                model.open(FileReference(path: path, line: line), from: folder)
            } else {
                model.open(folder.appending(path: path, directoryHint: .notDirectory))
            }
        case .related(let file):
            model.open(folder.appending(path: file.path, directoryHint: .notDirectory))
        case .symbol(let symbol):
            if let url = symbol.url ?? model.selectedDocument?.url { model.go(to: Location(url: url, range: symbol.range)) }
        case .line(let line):
            let start = Position(line: line - 1, character: 0)
            if let url = model.selectedDocument?.url { model.go(to: Location(url: url, range: PositionRange(start: start, end: start))) }
        }
    }

    private func close() { model.isOpenQuicklyVisible = false }
}

private struct ItemRow<Icon: View>: View {
    let name: String
    let detail: String
    var indent = 0
    let isSelected: Bool
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(spacing: 8) {
            icon.frame(width: 18)
            Text(verbatim: name).layoutPriority(1)
            Text(verbatim: detail)
                .foregroundStyle(.secondary)
                .truncationMode(.head)
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .padding(.leading, CGFloat(indent) * 16)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(isSelected ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 10))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
