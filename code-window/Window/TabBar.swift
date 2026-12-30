import LanguageClient
import SwiftUI
import Workspace
import Syntax

/// The open files and terminals, with details of the selected one at the end.
struct TabBar: View {
    let model: WindowModel
    let pane: Pane

    private var isActive: Bool { model.activePaneID == pane.id }

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 2) {
                        ForEach(pane.tabs.map(TabReference.init)) { tab in
                            TabSlot(tab: tab, model: model, pane: pane)
                        }
                    }
                    .padding(.horizontal, 6)
                }
                .scrollIndicators(.never)
                .onChange(of: pane.selectedID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            // Only one pane says where the cursor is, to leave room for tabs.
            let shown = isActive ? pane.selected : nil
            if let document = shown?.document, document.state == .ready {
                CursorPosition(document: document)
            }
            switch shown {
            case .terminal(let session):
                Text(verbatim: session.displayPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: 260)
                    .fixedSize()
                    .padding(.horizontal, 10)
            default:
                EmptyView()
            }
        }
        .frame(height: 34)
        .background(Color(nsColor: SyntaxTheme.background))
        .overlay(alignment: .bottom) { Divider() }
        .overlay(alignment: .top) {
            if isActive, model.paneCount > 1 { Color.accentColor.frame(height: 2) }
        }
        .background { FrameReporter { [anchors = model.anchors, id = pane.id] in anchors.tabBars.setObject($0, forKey: id as NSUUID) } }
    }
}

/// Stands in for a tab. SwiftUI can keep the items of a list after they're
/// gone, so nothing in a tab holds the document or terminal itself, or it
/// would stay in memory.
private struct TabReference: Identifiable {
    let id: Tab.ID

    init(_ tab: Tab) { id = tab.id }
}

/// Reads what a tab shows from its document or terminal.
private struct TabSlot: View {
    let tab: TabReference
    let model: WindowModel
    let pane: Pane

    var body: some View {
        HStack(spacing: 0) {
            if let content = model.tab(for: tab.id) {
                TabItem(
                    id: tab.id, name: content.name, hint: content.document.flatMap { model.tabHints[model.relativePath(of: $0.url)] },
                    detail: content.detail, status: status(of: content),
                    symbol: symbol(of: content), isSelected: pane.selectedID == tab.id,
                    isPreview: model.previewID == tab.id, problem: worstProblem(of: content), model: model)
            }
        }
        .contextMenu {
            if let content = model.tab(for: tab.id) { TabMenu(tab: content, model: model) }
        }
        .background { FrameReporter { [anchors = model.anchors, id = tab.id] in anchors.tabs.setObject($0, forKey: id as NSUUID) } }
    }

    private func status(of tab: Tab) -> TabItem.Status {
        switch tab {
        case .file(let document): document.isDirty ? .edited : .normal
        case .mirror(let mirror): mirror.document.isDirty ? .edited : .normal
        case .terminal(let session): session.runningCommand != nil ? .running : session.hasFailed ? .failed : .normal
        case .chat(let model): model.session.pending != nil ? .failed : model.session.isBusy ? .running : .normal
        case .git, .preview, .running, .api: .normal
        }
    }

    private func worstProblem(of tab: Tab) -> Problem.Severity? {
        tab.document?.problems.lazy.map(\.severity).filter { $0 == .error || $0 == .warning }.min { $0.rawValue < $1.rawValue }
    }

    /// Files have an icon of their own.
    private func symbol(of tab: Tab) -> String? {
        switch tab {
        case .file, .mirror: nil
        case .terminal: "terminal"
        case .git: "arrow.triangle.branch"
        case .preview: "eye"
        case .api: "network"
        case .chat: "bubble.left.and.text.bubble.right"
        case .running: "gauge.with.dots.needle.33percent"
        }
    }
}

private struct TabMenu: View {
    let tab: Tab
    let model: WindowModel

    var body: some View {
        Button("Close") { model.requestClose(tab) }
        Button("Close Others") { model.closeOthers(than: tab) }
        Button("Close Saved") { model.closeSaved(in: tab) }
        if let url = tab.document?.url {
            Divider()
            Button("Reveal in Explorer") { model.reveal(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Copy Relative Path") { model.copy(model.relativePath(of: url)) }
            Button("Copy Path") { model.copy(url.plainPath) }
        }
    }
}

private struct TabItem: View {
    enum Status { case normal, edited, running, failed }

    let id: Tab.ID
    let name: String
    /// The folder, for a name that many files have.
    let hint: String?
    let detail: String
    let status: Status
    let symbol: String?
    let isSelected: Bool
    let isPreview: Bool
    let problem: Problem.Severity?
    let model: WindowModel
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 5) {
            if let symbol {
                Image(systemName: status == .failed ? "exclamationmark.circle" : symbol)
                    .foregroundStyle(status == .failed ? .red : .secondary)
                    .imageScale(.small)
            } else {
                FileIcon(name: name)
                    .imageScale(.small)
            }
            Text(verbatim: name)
                .italic(isPreview)
                .lineLimit(1)
                .foregroundStyle(problem == .error ? AnyShapeStyle(.red) : problem == .warning ? AnyShapeStyle(.orange) : AnyShapeStyle(isSelected ? .primary : .secondary))
            if let hint {
                Text(verbatim: hint)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: 180)
                    .fixedSize()
            }
            // Color alone wouldn't show it to everyone.
            if let problem { ProblemIcon(severity: problem).imageScale(.small) }
            Button(action: close) {
                // A dot marks unsaved changes or a running command, until the
                // pointer is over it.
                Image(systemName: hasDot && !isHovering ? "circle.fill" : "xmark")
                    .imageScale(.small)
                    .scaleEffect(hasDot && !isHovering ? 0.7 : 1)
                    .frame(width: 16, height: 16)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .opacity(isSelected || isHovering || hasDot ? 1 : 0)
            .accessibilityHidden(true)
        }
        .font(.callout)
        .foregroundStyle(isSelected ? .primary : .secondary)
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .frame(height: 26)
        .background(isSelected ? AnyShapeStyle(.fill.secondary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
        .contentShape(.rect)
        .onHover { isHovering = $0 }
        .onTapGesture(perform: activate)
        .gesture(
            DragGesture(minimumDistance: 5)
                .onChanged { _ in model.dragMoved(.tab(id)) }
                .onEnded { _ in model.dragEnded() })
        .help(Text(verbatim: detail))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, activate)
        .accessibilityAction(named: "Close", close)
    }

    private var hasDot: Bool { status == .edited || status == .running }

    private var label: Text {
        switch status {
        case .edited: Text("\(name), edited")
        case .running: Text("Terminal \(name), running")
        case .failed: Text("Terminal \(name), last command failed")
        case .normal: symbol == "terminal" ? Text("Terminal \(name)") : Text(verbatim: name)
        }
    }

    private func activate() {
        if let tab = model.tab(for: id) { model.activate(tab) }
    }

    private func close() {
        if let tab = model.tab(for: id) { model.requestClose(tab) }
    }
}

/// Whether the language tools for a file are missing, starting or broken.
private struct ToolStatus: View {
    let document: Document

    var body: some View {
        if let tools = document.intelligence, let (kinds, _) = ServerKind.servers(forFile: document.name) {
            if tools.isInstalling {
                ProgressView().controlSize(.mini)
                Text("Installing…")
            } else if !tools.missing.isDisjoint(with: kinds) {
                Button("Install \(kinds[0].displayName) Tools") { tools.install() }
                    .buttonStyle(.link)
                    .help(Text(verbatim: tools.failure ?? ""))
            } else if !tools.loading.isDisjoint(with: kinds) {
                ProgressView().controlSize(.mini)
            } else if tools.failure != nil {
                Button("Restart Language Tools") { tools.restart() }
                    .buttonStyle(.link)
            }
        }
    }
}

/// On its own, because it changes with every key press.
private struct CursorPosition: View {
    let document: Document

    var body: some View {
        HStack(spacing: 10) {
            ToolStatus(document: document)
            if !document.showsRichText {
                Text("Line \(document.cursor.line), Column \(document.cursor.column)")
                    .monospacedDigit()
            }
            // Only said when it's not the usual.
            if document.encoding != Document.Encoding() {
                Menu(document.encoding.name) {
                    Button("Save as UTF-8") { try? document.save(as: Document.Encoding()) }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            if document.source?.textView.rules.lineEnding == "\r\n" { Text(verbatim: "CRLF") }
            if document.language == .modelfile {
                Button("Create") { document.window?.createModel(thenRun: false) }
                    .help("ollama create (⇧⌘R)")
                    .controlSize(.small)
                Button("Create and Run") { document.window?.createModel(thenRun: true) }
                    .help("ollama create, then ollama run (⌘R)")
                    .controlSize(.small)
            }
            if let language = document.language { Text(verbatim: language.displayName) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize()
        .padding(.horizontal, 10)
    }
}
