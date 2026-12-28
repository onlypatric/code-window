import SwiftUI
import Syntax

/// The open files, with where the cursor is at the end.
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
            if let document = model.selected, document.state == .ready {
                CursorPosition(document: document)
            }
        }
        .frame(height: 34)
        .background(Color(nsColor: SyntaxTheme.background))
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// Stands in for a document while reordering. SwiftUI keeps the items and
/// views of a reorderable container after they're gone, so nothing in a tab
/// may hold the document itself, or closed files would stay in memory.
private struct TabReference: Identifiable {
    let id: Document.ID

    init(_ document: Document) { id = document.id }
}

/// Reads what a tab shows from its document.
private struct TabSlot: View {
    let tab: TabReference
    let model: WindowModel

    var body: some View {
        HStack(spacing: 0) {
            if let document = model.tab(for: tab.id) {
                TabItem(
                    id: tab.id, name: document.name, path: document.url.path(percentEncoded: false),
                    isDirty: document.isDirty, isSelected: model.selectedID == tab.id,
                    isPreview: model.previewID == tab.id, model: model)
            }
        }
    }
}

private struct TabItem: View {
    let id: Document.ID
    let name: String
    let path: String
    let isDirty: Bool
    let isSelected: Bool
    let isPreview: Bool
    let model: WindowModel
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 5) {
            FileIcon(name: name)
                .imageScale(.small)
            Text(verbatim: name)
                .italic(isPreview)
                .lineLimit(1)
            Button(action: close) {
                // A dot marks unsaved changes until the pointer is over it.
                Image(systemName: isDirty && !isHovering ? "circle.fill" : "xmark")
                    .imageScale(.small)
                    .scaleEffect(isDirty && !isHovering ? 0.7 : 1)
                    .frame(width: 16, height: 16)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .opacity(isSelected || isHovering || isDirty ? 1 : 0)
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
        .help(Text(verbatim: path))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isDirty ? Text("\(name), edited") : Text(verbatim: name))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, activate)
        .accessibilityAction(named: "Close", close)
    }

    private func activate() {
        if let document = model.tab(for: id) { model.activate(document) }
    }

    private func close() {
        if let document = model.tab(for: id) { model.requestClose(document) }
    }
}

/// On its own, because it changes with every key press.
private struct CursorPosition: View {
    let document: Document

    var body: some View {
        HStack(spacing: 10) {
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
