import SwiftUI

/// The tabs and the selected file.
struct EditorArea: View {
    let model: WindowModel

    var body: some View {
        VStack(spacing: 0) {
            if !model.tabs.isEmpty { TabBar(model: model) }
            Group {
                if let document = model.selected {
                    DocumentView(document: document)
                        .id(document.id)
                } else {
                    ContentUnavailableView {
                        Label("No Editor", systemImage: "doc.text")
                    } description: {
                        if model.folder != nil { Text("Choose a file, or press ⇧⌘O to find one.") }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: SyntaxTheme.background))
    }
}

private struct DocumentView: View {
    let document: Document

    var body: some View {
        switch document.state {
        case .loading:
            Color.clear
        case .ready:
            if let editor = document.editor { CodeEditorHost(document: document, editor: editor) }
        case .unsupported(let reason):
            ContentUnavailableView {
                Label("Can’t Show This File", systemImage: "doc.questionmark")
            } description: {
                Text(verbatim: reason)
            } actions: {
                Button("Open in Default App") { NSWorkspace.shared.open(document.url) }
            }
        }
    }
}

/// The bottom panel for shell tabs. Empty until terminals exist.
struct TerminalPanel: View {
    var body: some View {
        ContentUnavailableView("No Terminal", systemImage: "terminal")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
    }
}
