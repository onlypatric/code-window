import SwiftUI

/// The sidebar: a row of icons to choose a section, and the section below it.
struct SidebarView: View {
    @Binding var section: SidebarSection

    var body: some View {
        VStack(spacing: 0) {
            Picker("Sidebar Section", selection: $section) {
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

            ContentUnavailableView {
                Label {
                    Text(section.emptyMessage)
                } icon: {
                    Image(systemName: section.symbol)
                }
            }
            .controlSize(.small)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

#Preview {
    @Previewable @State var section = SidebarSection.files
    SidebarView(section: $section)
        .frame(width: 240, height: 400)
}
