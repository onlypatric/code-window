import SwiftUI
import Workspace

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
            GoCommands()
            RunCommands()
            TabCommands()
        }

        Settings { SettingsView() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        LaunchTiming.mark("launching")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        KeyBindings.shared.start()
        LaunchTiming.mark("launched")
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        WindowModel.all.forEach { $0.remote?.refreshIfOld() }
    }

    /// In case the app ends without a chance to save then.
    func applicationWillResignActive(_ notification: Notification) {
        // So an agent in another app reads what you see.
        if UserDefaults.standard.bool(forKey: "saveOnLeaving") { WindowModel.all.forEach { $0.saveOnLeaving() } }
        WindowModel.all.forEach { $0.saveSession() }
    }

    /// Quitting would lose unsaved edits, so ask first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let count = WindowModel.all.flatMap(\.documents).count(where: \.isDirty)
        guard count > 0 else { return confirmStoppingCommands() }

        let alert = NSAlert()
        alert.messageText = String(localized: "Save changes before quitting?")
        alert.informativeText = count == 1 ? String(localized: "1 unsaved file") : String(localized: "\(count) unsaved files")
        alert.addButton(withTitle: String(localized: "Save All"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Don’t Save")).hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return WindowModel.all.allSatisfy { $0.saveAll() } ? confirmStoppingCommands() : .terminateCancel
        case .alertThirdButtonReturn:
            return confirmStoppingCommands()
        default:
            return .terminateCancel
        }
    }

    private func confirmStoppingCommands() -> NSApplication.TerminateReply {
        guard WindowModel.all.flatMap(\.tabs).contains(where: { $0.terminal?.isBusy == true }) else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = String(localized: "Quit and stop running commands?")
        alert.addButton(withTitle: String(localized: "Quit"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    /// Ends every shell, so nothing keeps running unseen.
    func applicationWillTerminate(_ notification: Notification) {
        WindowModel.all.forEach { $0.saveSession() }
        TerminalSession.terminateAll(WindowModel.all.flatMap(\.tabs).compactMap(\.terminal))
    }
}
