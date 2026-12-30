import GitClient
import SwiftUI
import UniformTypeIdentifiers
import Syntax
import Workspace

/// The file tree in the sidebar.
struct FileExplorer: View {
    @Bindable var model: WindowModel
    let root: FileNode

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: $model.explorerSelection) {
                Section {
                    ForEach(root.children ?? []) { node in
                        FileTreeRow(node: node, model: model)
                    }
                    // Between or below the top rows means the project's folder.
                    .onInsert(of: [.fileURL]) { _, _ in
                        let urls = DroppedFiles.urls(), moving = NSEvent.modifierFlags.contains(.command)
                        Task { model.drop(urls, into: root.item.url, movingOutsiders: moving) }
                    }
                } header: {
                    Text(verbatim: root.item.name)
                        .foregroundStyle(model.dropFolder == root.item.url ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                        .onDrop(of: [.fileURL], delegate: FolderDrop(model: model, folder: root.item.url))
                }
            }
            .listStyle(.sidebar)
            // Code projects have long trees, so keep the rows compact.
            .environment(\.sidebarRowSize, .small)
            .environment(\.gitMarks, model.git?.marks ?? [:])
            .environment(\.problemMarks, model.problemMarks)
            .onChange(of: model.selectedDocument?.url, initial: true) {
                Task { await model.revealSelected() }
            }
            .onChange(of: model.revealed) { _, url in
                guard let url else { return }
                model.revealed = nil
                Task {
                    // Folders that just opened need a moment to have rows.
                    try? await Task.sleep(for: .milliseconds(80))
                    proxy.scrollTo(url)
                }
            }
            .onChange(of: model.renaming) { _, url in
                // A row out of view doesn't exist, and couldn't take the keyboard.
                if let url { proxy.scrollTo(url) }
            }
        }
        // One menu for the whole list, so it knows about every selected row.
        .contextMenu(forSelectionType: URL.self) { urls in
            if urls.count > 1 {
                SelectionMenu(urls: FileOperations.outermost(urls), model: model)
            } else if let url = urls.first {
                FileMenu(url: url, model: model)
            } else {
                NewItemButtons(model: model, folder: root.item.url)
            }
        } primaryAction: { urls in
            // A double click keeps the tab that a single click only previews.
            guard urls.count <= 10 else { return }
            for url in urls.sorted(by: { $0.plainPath < $1.plainPath }) where model.isFile(url) { model.open(url) }
        }
        .onChange(of: model.explorerSelection) { _, urls in
            if urls.count == 1, let url = urls.first { model.explorerDidSelect(url) }
        }
        .background {
            ReturnKey {
                guard model.renaming == nil, model.explorerSelection.count == 1,
                      let url = model.explorerSelection.first else { return false }
                model.renaming = url
                return true
            } trash: {
                guard model.renaming == nil, !model.explorerSelection.isEmpty else { return false }
                model.askToTrash(model.explorerSelection)
                return true
            }
        }
        .onDeleteCommand {
            if model.renaming == nil { model.askToTrash(model.explorerSelection) }
        }
        .onCopyCommand {
            FileOperations.outermost(model.explorerSelection).map { NSItemProvider(object: $0 as NSURL) }
        }
        .onPasteCommand(of: [.fileURL]) { _ in
            model.pasteFiles(DroppedFiles.urls(on: .general))
        }
    }
}

/// A file, or a folder with the rows inside it.
private struct FileTreeRow: View {
    @Bindable var node: FileNode
    let model: WindowModel

    var body: some View {
        if node.item.isDirectory {
            DisclosureGroup(isExpanded: $node.isExpanded) {
                ForEach(node.children ?? []) { child in
                    FileTreeRow(node: child, model: model)
                }
            } label: {
                FileLabel(item: node.item, model: model)
            }
            .tag(node.id)
        } else {
            FileLabel(item: node.item, model: model)
                .tag(node.id)
        }
    }
}

private struct FileLabel: View {
    let item: FileItem
    let model: WindowModel
    @Environment(\.gitMarks) private var marks
    @Environment(\.problemMarks) private var problems

    var body: some View {
        Label {
            if model.renaming == item.url {
                RenameField(name: item.name) { model.finishRenaming(item.url, to: $0) }
            } else {
                Text(verbatim: item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                if let severity = problems[item.url.plainPath] { ProblemIcon(severity: severity).imageScale(.small) }
                if let kind = marks[item.url.plainPath] { ChangeMark(kind: kind) }
            }
        } icon: {
            FileIcon(name: item.name, isDirectory: item.isDirectory)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        // The real file or folder goes along, so other apps take it too.
        .itemProvider { NSItemProvider(object: item.url as NSURL) }
        // A drop on a file means the folder it's in.
        .onDrop(of: [.fileURL], delegate: FolderDrop(
            model: model, folder: item.isDirectory ? item.url : item.url.deletingLastPathComponent()))
        .background {
            if item.isDirectory, model.dropFolder == item.url {
                RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.3)).padding(.horizontal, -4)
            }
        }
    }
}

extension EnvironmentValues {
    /// The changed files by full path, worked out once for the whole tree.
    @Entry var gitMarks: [String: FileChange.Kind] = [:]
    /// The worst problem of files and folders, by full path.
    @Entry var problemMarks: [String: Problem.Severity] = [:]
}

/// A letter for a file that isn't committed as it is.
private struct ChangeMark: View {
    let kind: FileChange.Kind

    var body: some View {
        Text(verbatim: letter)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .help(Text(meaning))
            .accessibilityLabel(Text(meaning))
    }

    private var letter: String {
        switch kind { case .new: "N"; case .conflicted: "!"; default: "M" }
    }
    private var color: Color {
        switch kind { case .new: .green; case .conflicted: .red; default: .orange }
    }
    private var meaning: LocalizedStringResource {
        switch kind { case .new: "New"; case .conflicted: "Needs your help"; default: "Changed" }
    }
}

/// Editing a name in place. Nil means it was cancelled.
///
/// An AppKit field, because SwiftUI can't move the keyboard from the editor
/// (an AppKit view) into a list row that has only just appeared.
private struct RenameField: NSViewRepresentable {
    let name: String
    let onFinish: (String?) -> Void

    func makeNSView(context: Context) -> NSTextField {
        let field = Field(string: name)
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = true
        field.focusRingType = .exterior
        field.lineBreakMode = .byTruncatingMiddle
        field.cell?.isScrollable = true
        field.setAccessibilityLabel(String(localized: "Name"))
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.onFinish = onFinish
    }

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var onFinish: (String?) -> Void
        private var isCancelled = false

        init(onFinish: @escaping (String?) -> Void) { self.onFinish = onFinish }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            isCancelled = true
            control.window?.makeFirstResponder(nil)
            return true
        }

        /// Also runs when the person clicks elsewhere, which keeps the new
        /// name, as in Finder.
        func controlTextDidEndEditing(_ notification: Notification) {
            onFinish(isCancelled ? nil : (notification.object as? NSTextField)?.stringValue)
        }
    }

    private final class Field: NSTextField {
        private var hasTakenFocus = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, !hasTakenFocus else { return }
            hasTakenFocus = true
            // After the list has finished placing the row.
            Task { [weak self] in
                guard let self, let window, window.makeFirstResponder(self) else { return }
                // Select the name without its extension, ready to be replaced.
                let base = (stringValue as NSString).deletingPathExtension
                currentEditor()?.selectedRange = NSRange(location: 0, length: base.utf16.count)
            }
        }
    }
}

private struct NewItemButtons: View {
    let model: WindowModel
    let folder: URL

    var body: some View {
        Button("New File") { model.createItem(in: folder, isDirectory: false) }
        Button("New Folder") { model.createItem(in: folder, isDirectory: true) }
    }
}

private struct FileMenu: View {
    let url: URL
    let model: WindowModel

    var body: some View {
        let isDirectory = !model.isFile(url)
        let folder = isDirectory ? url : url.deletingLastPathComponent()
        NewItemButtons(model: model, folder: folder)
        Divider()
        Button("Rename") { model.renaming = url }
        Button("Duplicate") { model.duplicate([url]) }
        Button("Move to Trash…", role: .destructive) { model.askToTrash([url]) }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        Button("New Terminal Here") { model.newTerminal(in: folder) }
        if SourceLanguage(fileName: url.lastPathComponent) == .shell {
            Button("Make Executable") { model.makeExecutable(url) }
        }
        Button("Copy Relative Path") { model.copy(model.relativePath(of: url)) }
        Button("Copy Path") { model.copy(url.plainPath) }
    }
}

/// What can be done to several selected items at once.
private struct SelectionMenu: View {
    let urls: [URL]
    let model: WindowModel

    var body: some View {
        let files = urls.filter(model.isFile)
        if !files.isEmpty {
            Button(files.count == 1 ? "Open File" : "Open \(files.count) Files") { for url in files { model.open(url) } }
                .disabled(files.count > 20)
        }
        // Only items side by side have an obvious place for the new folder.
        if Set(urls.map { $0.deletingLastPathComponent().plainPath }).count == 1 {
            Button("New Folder with \(urls.count) Items") { model.groupInNewFolder(urls) }
        }
        Divider()
        Button("Duplicate \(urls.count) Items") { model.duplicate(urls) }
        Button("Move \(urls.count) Items to Trash…", role: .destructive) { model.askToTrash(urls) }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) }
        if !files.isEmpty, files.allSatisfy({ SourceLanguage(fileName: $0.lastPathComponent) == .shell }) {
            Button("Make Executable") { for url in files { model.makeExecutable(url) } }
        }
        Button("Copy Relative Paths") { model.copy(urls.map { model.relativePath(of: $0) }.joined(separator: "\n")) }
        Button("Copy Paths") { model.copy(urls.map(\.plainPath).joined(separator: "\n")) }
    }
}

/// A symbol for a kind of file, with a few quiet colors.
struct FileIcon: View {
    let name: String
    var isDirectory = false

    var body: some View {
        let (symbol, color) = appearance
        Image(systemName: symbol)
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }

    private var appearance: (String, Color) {
        if isDirectory { return ("folder", .accentColor) }
        return switch (name as NSString).pathExtension.lowercased() {
        case "js", "mjs", "cjs": ("curlybraces", .yellow)
        case "ts", "mts", "cts": ("curlybraces", .blue)
        case "jsx", "tsx": ("atom", .cyan)
        case "html", "htm": ("chevron.left.forwardslash.chevron.right", .orange)
        case "css", "scss": ("paintbrush", .purple)
        case "json", "jsonc", "yml", "yaml", "toml": ("gearshape", .secondary)
        case "py", "pyi": ("chevron.left.forwardslash.chevron.right", .green)
        case "sh", "zsh", "bash": ("terminal", .secondary)
        case "md", "markdown": ("text.document", .secondary)
        case "png", "jpg", "jpeg", "gif", "webp", "svg", "ico": ("photo", .secondary)
        default: ("document", .secondary)
        }
    }
}
