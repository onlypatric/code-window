import SwiftUI

/// One window: the sidebar, the editor, and the terminal panel under it.
struct ContentView: View {
    @State var model = WindowModel()

    var body: some View {
        NavigationSplitView(columnVisibility: $model.columnVisibility) {
            SidebarView(section: $model.sidebarSection)
                .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 400)
        } detail: {
            VSplitView {
                EditorArea()
                    .frame(minHeight: 150)
                    .layoutPriority(1)
                if model.isTerminalVisible {
                    TerminalPanel()
                        .frame(minHeight: 100, idealHeight: 220)
                }
            }
            .frame(minWidth: 400)
        }
        .navigationTitle("Code Window")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: $model.isTerminalVisible) {
                    Label("Terminal", systemImage: "rectangle.bottomthird.inset.filled")
                }
                .help("Show or Hide Terminal (⌃`)")
            }
        }
        .focusedSceneValue(model)
    }
}

#Preview("Window") {
    ContentView()
        .frame(width: 1000, height: 650)
}

#Preview("Terminal Open") {
    let model = WindowModel()
    model.isTerminalVisible = true
    return ContentView(model: model)
        .frame(width: 1000, height: 650)
}
