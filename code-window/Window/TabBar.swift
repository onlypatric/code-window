import LanguageClient
import SwiftUI
import Syntax

/// The open files and terminals, with details of the selected one at the end.
struct TabBar: View {
    let model: WindowModel

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 2) {
                        ForEach(model.tabs.map(TabReference.init)) { tab in
                            TabSlot(tab: tab, model: model)
                        }
                        .reorderable()
                    }
                    .padding(.horizontal, 6)
                    .reorderContainer(for: TabReference.self) { model.move($0) }
                }
                .scrollIndicators(.never)
                .onChange(of: model.selectedID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            switch model.selected {
            case .file(let document) where document.state == .ready:
                CursorPosition(document: document)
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
    }
}

/// Stands in for a tab while reordering. SwiftUI keeps the items and
/// views of a reorderable container after they're gone, so nothing in a tab
/// may hold the document or terminal itself, or it would stay in memory.
private struct TabReference: Identifiable {
    let id: Tab.ID

    init(_ tab: Tab) { id = tab.id }
}

/// Reads what a tab shows from its document or terminal.
private struct TabSlot: View {
    let tab: TabReference
    let model: WindowModel

    var body: some View {
        HStack(spacing: 0) {
            if let content = model.tab(for: tab.id) {
                TabItem(
                    id: tab.id, name: content.name, detail: content.detail, status: status(of: content),
                    symbol: symbol(of: content), isSelected: model.selectedID == tab.id,
                    isPreview: model.previewID == tab.id, model: model)
            }
        }
    }

    private func status(of tab: Tab) -> TabItem.Status {
        switch tab {
        case .file(let document): document.isDirty ? .edited : .normal
        case .terminal(let session): session.runningCommand != nil ? .running : session.hasFailed ? .failed : .normal
        case .git: .normal
        }
    }

    /// Files have an icon of their own.
    private func symbol(of tab: Tab) -> String? {
        switch tab {
        case .file: nil
        case .terminal: "terminal"
        case .git: "arrow.triangle.branch"
        }
    }
}

private struct TabItem: View {
    enum Status { case normal, edited, running, failed }

    let id: Tab.ID
    let name: String
    let detail: String
    let status: Status
    let symbol: String?
    let isSelected: Bool
    let isPreview: Bool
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
            Text("Line \(document.cursor.line), Column \(document.cursor.column)")
                .monospacedDigit()
            if let language = document.language { Text(verbatim: language.displayName) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize()
        .padding(.horizontal, 10)
    }
}
