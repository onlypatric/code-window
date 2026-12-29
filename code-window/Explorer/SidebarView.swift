import SwiftUI
import UniformTypeIdentifiers

/// The sidebar: a row of icons to choose a section, and the section below it.
struct SidebarView: View {
    @Bindable var model: WindowModel

    var body: some View {
        VStack(spacing: 0) {
            SectionSwitcher(selection: $model.sidebarSection)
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
            } else if model.sidebarSection == .files, ContentView.isAboutToReopen || model.folder != nil {
                // The tree is on its way; a placeholder would only flash.
                Color.clear
            } else {
                EmptySection(section: model.sidebarSection)
                    .onDrop(of: [.fileURL], delegate: ContentDrop(model: model))
            }
        }
    }
}

/// A segmented control made in AppKit: SwiftUI's takes a tenth of a second to
/// appear the first time, which is felt at launch.
private struct SectionSwitcher: NSViewRepresentable {
    @Binding var selection: SidebarSection

    func makeNSView(context: Context) -> NSSegmentedControl {
        let sections = SidebarSection.allCases
        let control = NSSegmentedControl(
            images: sections.map { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: String(localized: $0.title)) ?? NSImage() },
            trackingMode: .selectOne, target: context.coordinator, action: #selector(Coordinator.choose))
        for (index, section) in sections.enumerated() {
            control.setToolTip(String(localized: section.title), forSegment: index)
        }
        control.segmentDistribution = .fillEqually
        control.setAccessibilityLabel(String(localized: "Sidebar Section"))
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.selection = $selection
        control.selectedSegment = SidebarSection.allCases.firstIndex(of: selection) ?? 0
    }

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    final class Coordinator: NSObject {
        var selection: Binding<SidebarSection>

        init(selection: Binding<SidebarSection>) { self.selection = selection }

        @objc func choose(_ control: NSSegmentedControl) {
            let sections = SidebarSection.allCases
            if sections.indices.contains(control.selectedSegment) { selection.wrappedValue = sections[control.selectedSegment] }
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
