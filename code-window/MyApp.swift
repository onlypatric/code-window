import SwiftUI

@main struct MyApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .defaultSize(width: 1100, height: 720)
        .commands {
            SidebarCommands()
            ViewCommands()
        }
    }
}

/// View menu items for the frontmost window.
struct ViewCommands: Commands {
    @FocusedValue(WindowModel.self) private var model

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button(model?.isTerminalVisible == true ? "Hide Terminal" : "Show Terminal") {
                model?.isTerminalVisible.toggle()
            }
            .keyboardShortcut("`", modifiers: .control)
            .disabled(model == nil)

            Divider()

            ForEach(SidebarSection.allCases) { section in
                Button {
                    model?.show(section)
                } label: {
                    Text(section.title)
                }
                .keyboardShortcut(section.shortcut, modifiers: [.control, .command])
            }
            .disabled(model == nil)

            Divider()
        }
    }
}
