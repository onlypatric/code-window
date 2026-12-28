import SwiftUI

/// File menu: opening, saving and closing.
struct FileCommands: Commands {
    @FocusedValue(WindowModel.self) private var model
    @FocusedValue(\.openFolder) private var openFolder
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New File") {
                if let model, let folder = model.folderForNewItems { model.createItem(in: folder, isDirectory: false) }
            }
            .keyboardShortcut("n")
            .disabled(model?.folder == nil)

            Button("New Terminal") { model?.newTerminal() }
                .keyboardShortcut("t")
                .disabled(model == nil)

            Button("Open Folder…") {
                (openFolder ?? OpenFolderAction(openWindow: openWindow))()
            }
            .keyboardShortcut("o")

            Button("Open Quickly…") { model?.openQuickly(with: "") }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(model?.folder == nil)

            // The shortcut people know from VS Code.
            Button("Go to File…") { model?.openQuickly(with: "") }
                .keyboardShortcut("p")
                .disabled(model?.folder == nil)
        }

        CommandGroup(replacing: .saveItem) {
            Button(model?.selected == nil ? "Close Window" : "Close Tab") {
                if let model, let tab = model.selected {
                    model.requestClose(tab)
                } else {
                    NSApp.keyWindow?.performClose(nil)
                }
            }
            .keyboardShortcut("w")

            if model?.selected != nil {
                Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                    .keyboardShortcut("w", modifiers: [.command, .shift])
            }

            Divider()

            Button("Save") {
                if let model, let document = model.selectedDocument { model.save(document) }
            }
            .keyboardShortcut("s")
            .disabled(model?.selectedDocument?.isDirty != true)

            Button("Save All") { model?.saveAll() }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(model?.hasUnsavedChanges != true)
        }
    }
}

/// Edit menu: commands for code.
struct EditorCommands: Commands {
    @FocusedValue(WindowModel.self) private var model

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Menu("Find") {
                FindButton("Find…", .showFindInterface, "f", model: model)
                FindButton("Find and Replace…", .showReplaceInterface, "f", [.command, .option], model: model)
                    .disabled(model?.selectedDocument == nil)
                FindButton("Find Next", .nextMatch, "g", model: model)
                FindButton("Find Previous", .previousMatch, "g", [.command, .shift], model: model)
                FindButton("Use Selection for Find", .setSearchString, "e", model: model)
            }
            .disabled(model?.selected == nil)

            Button("Find in Folder…") { model?.showSearch() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(model?.folder == nil)

            Button("Show Completions") { model?.selectedDocument?.editor?.completions.show() }
                .keyboardShortcut(.space, modifiers: .control)
                .disabled(model?.canAskAboutCode != true)
            Button("Quick Fix…") { model?.showFixes() }
                .keyboardShortcut(".")
                .disabled(model?.canAskAboutCode != true)
            Button("Rename Symbol…") { model?.askToRename() }
                .keyboardShortcut("e", modifiers: [.control, .command])
                .disabled(model?.canAskAboutCode != true)
            Button("Format File") { model?.formatFile() }
                .keyboardShortcut("f", modifiers: [.option, .shift])
                .disabled(model?.canAskAboutCode != true)
            Button("Toggle Comment") { model?.selectedDocument?.editor?.textView.toggleComment() }
                .keyboardShortcut("/")
                .disabled(model?.selectedDocument?.state != .ready)
        }
    }
}

/// One action of the system's find bar, for the selected file.
private struct FindButton: View {
    let title: LocalizedStringKey
    let action: NSTextFinder.Action
    let key: KeyEquivalent
    let modifiers: EventModifiers
    let model: WindowModel?

    init(_ title: LocalizedStringKey, _ action: NSTextFinder.Action, _ key: KeyEquivalent,
         _ modifiers: EventModifiers = .command, model: WindowModel?) {
        self.title = title
        self.action = action
        self.key = key
        self.modifiers = modifiers
        self.model = model
    }

    var body: some View {
        Button(title) { model?.selected?.find(action) }
            .keyboardShortcut(key, modifiers: modifiers)
    }
}

/// View menu: text size, panels and sidebar sections.
struct ViewCommands: Commands {
    @FocusedValue(WindowModel.self) private var model

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            let settings = EditorSettings.shared
            Button("Bigger Text") { settings.setFontSize(settings.fontSize + 1) }
                .keyboardShortcut("+")
            Button("Smaller Text") { settings.setFontSize(settings.fontSize - 1) }
                .keyboardShortcut("-")
            Button("Actual Size") { settings.setFontSize(EditorSettings.defaultFontSize) }
                .keyboardShortcut("0")
            Divider()
        }

        CommandGroup(after: .sidebar) {
            Button(model?.selected?.terminal == nil ? "Go to Terminal" : "Go to Editor") {
                model?.switchToTerminal()
            }
            .keyboardShortcut("`", modifiers: .control)
            .disabled(model == nil)

            Button("Git") { model?.openGit() }
                .keyboardShortcut("g", modifiers: [.control, .command])
                .disabled(model?.folder == nil)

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

/// Go menu: finding the right line.
struct GoCommands: Commands {
    @FocusedValue(WindowModel.self) private var model

    var body: some Commands {
        CommandMenu("Go") {
            Button("Back") { model?.goBack() }
                .keyboardShortcut("-", modifiers: .control)
                .disabled(model?.history.back.isEmpty != false)
            Button("Forward") { model?.goForward() }
                .keyboardShortcut("-", modifiers: [.control, .shift])
                .disabled(model?.history.forward.isEmpty != false)
            Divider()
            Button("Go to Definition") { model?.goToDefinition() }
                .keyboardShortcut("j", modifiers: [.control, .command])
                .disabled(model?.canAskAboutCode != true)
            Button("Find References") { model?.findReferences() }
                .keyboardShortcut("r", modifiers: [.control, .command])
                .disabled(model?.canAskAboutCode != true)
            Divider()
            Button("Go to Symbol…") { model?.openQuickly(with: "@") }
                .keyboardShortcut("j", modifiers: [.command, .shift])
                .disabled(model?.selectedDocument == nil)
            Button("Go to Line…") { model?.openQuickly(with: ":") }
                .keyboardShortcut("l")
                .disabled(model?.selectedDocument == nil)
            Divider()
            Button("Restart Language Tools") { model?.intelligence?.restart() }
                .disabled(model?.intelligence == nil)
        }
    }
}

/// Run menu: scripts.
struct RunCommands: Commands {
    @FocusedValue(WindowModel.self) private var model

    var body: some Commands {
        CommandMenu("Run") {
            Button("Run Script") { model?.runSelected() }
                .keyboardShortcut("r")
                .disabled(model?.canRun != true)
            Button("Make Script Executable") {
                if let url = model?.selectedDocument?.url { model?.makeExecutable(url) }
            }
            .disabled(model?.canRun != true)
        }
    }
}

/// Tabs menu: moving between tabs.
struct TabCommands: Commands {
    @FocusedValue(WindowModel.self) private var model

    var body: some Commands {
        CommandMenu("Tabs") {
            let count = model?.tabs.count ?? 0
            Button("Next Tab") { model?.selectNeighbor(offset: 1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
                .disabled(count < 2)
            Button("Previous Tab") { model?.selectNeighbor(offset: -1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
                .disabled(count < 2)
            Divider()
            ForEach(1...9, id: \.self) { number in
                Button("Tab \(number)") { model?.select(at: number - 1) }
                    .keyboardShortcut(KeyEquivalent(Character("\(number)")))
                    .disabled(number > count)
            }
        }
    }
}
