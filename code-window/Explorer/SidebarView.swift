import SwiftUI
import UniformTypeIdentifiers

/// The sidebar: a row of icons to choose a section, and the section below it.
struct SidebarView: View {
    @Bindable var model: WindowModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Sidebar Section", selection: $model.sidebarSection) {
                ForEach(SidebarSection.allCases) { section in
                    Label {
                        Text(section.title)
                    } icon: {
                        Image(systemName: section.symbol)
                    }
                    .labelStyle(.iconOnly)
                    .help(Text(section.title))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal)
            .padding(.bottom, 8)

            if model.sidebarSection == .files, let root = model.root {
                FileExplorer(model: model, root: root)
            } else if model.sidebarSection == .search, model.folder != nil {
                SearchPanel(window: model, model: model.search)
            } else if model.sidebarSection == .outline, let document = model.selectedDocument {
                OutlinePanel(window: model, document: document)
                    .id(document.id)
            } else if model.sidebarSection == .imports, model.folder != nil {
                ImportsPanel(window: model, model: model.imports)
            } else if model.sidebarSection == .review, model.folder != nil {
                ReviewPanel(window: model)
            } else if model.sidebarSection == .problems {
                ProblemsPanel(window: model)
            } else {
                EmptySection(section: model.sidebarSection)
                    .onDrop(of: [.fileURL], delegate: ContentDrop(model: model))
            }
        }
    }
}

private struct EmptySection: View {
    let section: SidebarSection
    @Environment(\.openFolder) private var openFolder

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(section.emptyMessage)
            } icon: {
                Image(systemName: section.symbol)
            }
        } actions: {
            if section == .files {
                Button("Open Folder…") { openFolder() }
            }
        }
        .controlSize(.small)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
