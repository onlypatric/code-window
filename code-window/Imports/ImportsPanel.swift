import LanguageClient
import SwiftUI
import Workspace

/// The import tree in the sidebar: what the open file imports and who uses
/// it, then the whole project from its routes down.
struct ImportsPanel: View {
    let window: WindowModel
    let model: ImportsModel
    @State private var filter = ""

    var body: some View {
        Group {
            if let graph = model.graph, !graph.imports.isEmpty {
                VStack(spacing: 0) {
                    TextField("Filter Files", text: $filter)
                        .textFieldStyle(.roundedBorder)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 6)
                    List {
                        if filter.isEmpty {
                            sections(graph)
                        } else {
                            matches(graph)
                        }
                    }
                    .listStyle(.sidebar)
                }
            } else if model.isBuilding || model.graph == nil {
                ProgressView("Reading imports…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("No JavaScript or TypeScript", systemImage: "point.3.connected.trianglepath.dotted")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: model.changes) {
            // A burst of saves is read once.
            if model.graph != nil { try? await Task.sleep(for: .milliseconds(500)) }
            guard !Task.isCancelled, let folder = window.folder else { return }
            await model.update(root: folder) { await window.filePaths() }
        }
    }

    @ViewBuilder private func sections(_ graph: ImportGraph) -> some View {
        if let path = currentPath, graph.imports[path] != nil || graph.importers[path] != nil {
            Section {
                let routes = graph.routes(using: path)
                if !routes.isEmpty {
                    DisclosureGroup("Used on ^[\(routes.count) route](inflect: true)") {
                        ForEach(routes, id: \.path) { route in
                            ImportedFileRow(window: window, path: route.path, title: route.address)
                        }
                    }
                }
                CountedGroup(title: "Imports", count: graph.imports[path]?.count ?? 0, isExpanded: true) {
                    ForEach(graph.imports[path] ?? [], id: \.path) { link in
                        ImportNode(window: window, graph: graph, path: link.path, above: [path], upward: false)
                    }
                }
                CountedGroup(title: "Used By", count: graph.importers[path]?.count ?? 0, isExpanded: true) {
                    ForEach(graph.importers[path] ?? [], id: \.self) { importer in
                        ImportNode(window: window, graph: graph, path: importer, above: [path], upward: true)
                    }
                }
            } header: {
                Text(verbatim: (path as NSString).lastPathComponent)
            }
        }

        Section("Project · \(graph.imports.count) files") {
            if !graph.routes.isEmpty {
                CountedGroup(title: "Routes", count: graph.routes.count) {
                    ForEach(graph.routes, id: \.path) { route in
                        ImportNode(window: window, graph: graph, path: route.path, title: title(of: route), above: [], upward: false)
                    }
                }
            }
            CountedGroup(title: "Import Circles", count: graph.cycles.count) {
                ForEach(graph.cycles, id: \.self) { cycle in
                    DisclosureGroup("\(cycle.count) files with \((cycle[0] as NSString).lastPathComponent)") {
                        ForEach(cycle, id: \.self) { ImportedFileRow(window: window, path: $0) }
                    }
                }
            }
            CountedGroup(title: "Broken Imports", count: graph.missing.count) {
                ForEach(Array(graph.missing.enumerated()), id: \.offset) { _, missing in
                    ImportedFileRow(window: window, path: missing.file, title: missing.specifier, line: missing.line)
                }
            }
            CountedGroup(title: "Not Imported Anywhere", count: graph.unused.count) {
                ForEach(graph.unused, id: \.self) { ImportedFileRow(window: window, path: $0) }
            }
            if let exports = window.imports.unusedExports {
                if exports.isEmpty { Text("Every export is used.").foregroundStyle(.secondary) }
                let dead = exports.filter { !$0.isUsedInside }, inside = exports.filter(\.isUsedInside)
                CountedGroup(title: "Unused Exports", count: dead.count, isExpanded: true) {
                    ForEach(dead, id: \.self) { export in
                        ImportedFileRow(window: window, path: export.path, title: export.name, line: export.line)
                    }
                }
                CountedGroup(title: "Only Used in Their File", count: inside.count) {
                    ForEach(inside, id: \.self) { export in
                        ImportedFileRow(window: window, path: export.path, title: export.name, line: export.line)
                    }
                }
            } else if window.imports.isFindingExports {
                ProgressView().controlSize(.small)
            } else {
                Button("Find Unused Exports") {
                    guard let folder = window.folder else { return }
                    Task { await window.imports.findUnusedExports(root: folder) }
                }
                .buttonStyle(.link)
            }
        }
    }

    @ViewBuilder private func matches(_ graph: ImportGraph) -> some View {
        let found = graph.imports.keys.filter { $0.localizedCaseInsensitiveContains(filter) }.sorted()
        ForEach(found.prefix(200), id: \.self) { path in
            ImportNode(window: window, graph: graph, path: path, above: [], upward: false)
        }
        if found.count > 200 { Text("\(found.count - 200) more").foregroundStyle(.secondary) }
    }

    /// The route's address, with what kind of file it is when it isn't a page.
    private func title(of route: ImportGraph.Route) -> String {
        let kind = ((route.path as NSString).lastPathComponent as NSString).deletingPathExtension
        let isPage = kind == "page" || route.path.contains("pages/")
        return isPage ? route.address : "\(route.address)  \(kind)"
    }

    private var currentPath: String? {
        guard let folder = window.folder, let url = window.selectedDocument?.url, url.isInside(folder) else { return nil }
        return String(url.plainPath.dropFirst(folder.plainPath.count + 1))
    }
}

/// A heading with a number that opens to show its rows.
private struct CountedGroup<Content: View>: View {
    let title: LocalizedStringKey
    let count: Int
    @State var isExpanded = false
    @ViewBuilder var content: Content

    var body: some View {
        if count > 0 {
            DisclosureGroup(isExpanded: $isExpanded) {
                content
            } label: {
                HStack {
                    Text(title)
                    Spacer()
                    Text(count, format: .number).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
    }
}

/// A file that opens to show what it imports, or who imports it.
private struct ImportNode: View {
    let window: WindowModel
    let graph: ImportGraph
    let path: String
    var title: String?
    /// The files on the way here, to stop at circles.
    let above: Set<String>
    let upward: Bool
    @State private var isExpanded = false

    var body: some View {
        let next = upward ? graph.importers[path] ?? [] : graph.imports[path]?.map(\.path) ?? []
        if above.contains(path) {
            ImportedFileRow(window: window, path: path, title: title, isCircle: true)
        } else if next.isEmpty {
            ImportedFileRow(window: window, path: path, title: title)
        } else {
            DisclosureGroup(isExpanded: $isExpanded) {
                // Only made when opened, so a big project costs nothing.
                if isExpanded {
                    ForEach(next, id: \.self) { child in
                        ImportNode(window: window, graph: graph, path: child, above: above.union([path]), upward: upward)
                    }
                }
            } label: {
                ImportedFileRow(window: window, path: path, title: title)
            }
        }
    }
}

/// A file's name and folder. Clicking it opens the file.
private struct ImportedFileRow: View {
    let window: WindowModel
    let path: String
    var title: String?
    var line: Int?
    var isCircle = false

    var body: some View {
        let name = (path as NSString).lastPathComponent
        let folder = (path as NSString).deletingLastPathComponent
        Button(action: open) {
            HStack(spacing: 5) {
                FileIcon(name: name)
                    .imageScale(.small)
                Text(verbatim: title ?? name)
                    .lineLimit(1)
                    .layoutPriority(1)
                // Names like index.tsx and page.tsx need their folder.
                Text(verbatim: title == nil ? folder : path)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
                if isCircle {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .foregroundStyle(.orange)
                        .imageScale(.small)
                        .help("Already above: these import each other")
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(Text(verbatim: path))
        .contextMenu {
            if let url = window.folder?.appending(path: path, directoryHint: .notDirectory) {
                Button("Reveal in Explorer") { window.reveal(url) }
                Button("Copy Relative Path") { window.copy(path) }
                Button("Move to Trash…", role: .destructive) { window.askToTrash([url]) }
            }
        }
    }

    private func open() {
        guard let folder = window.folder else { return }
        window.open(
            folder.appending(path: path, directoryHint: .notDirectory), asPreview: true,
            showing: line.map { .lines(PositionRange(start: Position(line: $0, character: 0), end: Position(line: $0, character: 0))) })
    }
}
