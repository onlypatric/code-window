import SwiftUI

@main struct MyApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        // One window per folder. Opening the same folder again goes to it.
        WindowGroup(for: URL.self) { $folder in
            ContentView(folder: $folder)
        }
        .defaultSize(width: 1100, height: 720)
        .commands {
            SidebarCommands()
            FileCommands()
            EditorCommands()
            ViewCommands()
            TabCommands()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Quitting would lose unsaved edits, so ask first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let count = WindowModel.all.flatMap(\.tabs).count(where: \.isDirty)
        guard count > 0 else { return .terminateNow }

        let alert = NSAlert()
        alert.messageText = String(localized: "Save changes before quitting?")
        alert.informativeText = String(localized: "Files with unsaved changes: \(count). They’ll be lost if you don’t save them.")
        alert.addButton(withTitle: String(localized: "Save All"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Don’t Save")).hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return WindowModel.all.allSatisfy { $0.saveAll() } ? .terminateNow : .terminateCancel
        case .alertThirdButtonReturn:
            return .terminateNow
        default:
            return .terminateCancel
        }
    }
}
