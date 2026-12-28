import SwiftUI

/// The tabs and what the selected one shows.
struct EditorArea: View {
    let model: WindowModel

    var body: some View {
        VStack(spacing: 0) {
            if !model.tabs.isEmpty { TabBar(model: model) }
            Group {
                switch model.selected {
                case .file(let document):
                    DocumentView(document: document, model: model)
                        .id(document.id)
                case .terminal(let session):
                    TabContent(view: session.view) { [weak model, id = session.id] in model?.tabDidAppear(id) }
                        .padding(.leading, 8)
                        .id(session.id)
                case .git(let git):
                    GitTab(model: git) { [weak model] in model?.open($0) }
                case nil:
                    ContentUnavailableView {
                        Label("No Open Tabs", systemImage: "doc.text")
                    } description: {
                        if model.folder != nil {
                            Text("Choose a file, or press ⇧⌘O to find one. ⌘T opens a terminal.")
                        }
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
    let model: WindowModel

    var body: some View {
        switch document.state {
        case .loading:
            Color.clear
        case .ready:
            if let editor = document.editor {
                TabContent(view: editor.view) { [weak model, id = document.id] in model?.tabDidAppear(id) }
            }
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
