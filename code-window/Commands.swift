import SwiftUI
import Syntax
import Workspace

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

            Button("Reopen Closed Tab") { model?.reopenClosedTab() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(model == nil)

            Button("Open Over SSH…") {
                if let model, let open = model.openProject { RemoteModel.open { open($0) } }
            }
            .disabled(model?.openProject == nil)
            Button("Open Folder…") {
                (openFolder ?? OpenFolderAction(openWindow: openWindow))()
            }
            .keyboardShortcut("o")

            Menu("Open Recent") {
                ForEach(RecentFolders.all, id: \.self) { url in
                    Button((url.plainPath as NSString).abbreviatingWithTildeInPath) {
                        (openFolder ?? OpenFolderAction(openWindow: openWindow)).open(url)
                    }
                }
                Divider()
                Button("Clear") { RecentFolders.clear() }
            }

            Button("Switch to Recent Folder…") { model?.showRecentFolders() }
                .keyboardShortcut("o", modifiers: [.command, .control])
                .disabled(model == nil)

            Button("Open Quickly…") { model?.openQuickly(with: "") }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(model?.folder == nil)

            Button("Related Files…") { model?.openQuickly(with: "~") }
                .keyboardShortcut("p", modifiers: [.control, .command])
                .disabled(model?.selectedDocument == nil)
            // The shortcut people know from VS Code.
            Button("Go to File…") { model?.openQuickly(with: "") }
                .keyboardShortcut("p")
                .disabled(model?.folder == nil)
        }

        CommandGroup(replacing: .saveItem) {
            Button(model?.selected != nil ? "Close Tab" : (model?.paneCount ?? 1) > 1 ? "Close Pane" : "Close Window") {
                if let model, let tab = model.selected {
                    model.requestClose(tab)
                } else if let model, model.paneCount > 1 {
                    model.close(model.activePane)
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

            Toggle("Trim Spaces on Save", isOn: Binding {
                EditorSettings.shared.user.trimOnSave ?? true
            } set: { EditorSettings.shared.user.trimOnSave = $0 })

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

            Button("Copy Related Paths for Agents") { model?.copyRelated() }
                .keyboardShortcut("a", modifiers: [.control, .command])
                .disabled(model?.selectedDocument == nil)
            Button("Copy Path with Line Numbers") { model?.copyReference() }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(model?.selectedDocument == nil)

            Button("Copy Problems for Agents") { model?.copyAllProblems() }
                .keyboardShortcut("c", modifiers: [.control, .command])
                .disabled(model == nil)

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
            Button("Apply Safe Fixes") { model?.applyAllSuggestions() }
                .disabled(model?.selectedDocument?.problems.contains { $0.fixes.contains(where: \.isSafe) } != true)
            Button("Format File") { model?.formatFile() }
                .keyboardShortcut("f", modifiers: [.option, .shift])
                .disabled(model?.canAskAboutCode != true)
            Button("Toggle Comment") { model?.selectedDocument?.editor?.textView.toggleComment() }
                .keyboardShortcut("/")
                .disabled(model?.selectedDocument?.state != .ready)

            Menu("Cursors") {
                LineButton("Select Next Occurrence", .nextOccurrence, KeyboardShortcut("d"), model: model)
                LineButton("Select All Occurrences", .allOccurrences, KeyboardShortcut("l", modifiers: [.command, .shift]), model: model)
                LineButton("Add Cursor Above", .cursorAbove, KeyboardShortcut(.upArrow, modifiers: [.command, .option]), model: model)
                LineButton("Add Cursor Below", .cursorBelow, KeyboardShortcut(.downArrow, modifiers: [.command, .option]), model: model)
            }

            Menu("Lines") {
                LineButton("Move Line Up", .moveUp, KeyboardShortcut(.upArrow, modifiers: .option), model: model)
                LineButton("Move Line Down", .moveDown, KeyboardShortcut(.downArrow, modifiers: .option), model: model)
                LineButton("Copy Line Up", .copyUp, KeyboardShortcut(.upArrow, modifiers: [.option, .shift]), model: model)
                LineButton("Copy Line Down", .copyDown, KeyboardShortcut(.downArrow, modifiers: [.option, .shift]), model: model)
                Divider()
                LineButton("Delete Line", .delete, KeyboardShortcut("k", modifiers: [.command, .shift]), model: model)
                LineButton("New Line Below", .insertBelow, KeyboardShortcut(.return, modifiers: .command), model: model)
                LineButton("New Line Above", .insertAbove, KeyboardShortcut(.return, modifiers: [.command, .shift]), model: model)
                LineButton("Join Lines", .join, KeyboardShortcut("j", modifiers: [.control, .shift]), model: model)
                Divider()
                LineButton("Indent", .indent, nil, model: model)
                LineButton("Outdent", .outdent, nil, model: model)
                Divider()
                LineButton("Sort Lines", .sortLines, nil, model: model)
                LineButton("Make Uppercase", .upperCase, nil, model: model)
                LineButton("Make Lowercase", .lowerCase, nil, model: model)
            }
        }
    }
}

/// A command on whole lines, for the selected file. Without a file its keys
/// stay free for whatever else is on screen.
private struct LineButton: View {
    let title: LocalizedStringKey
    let command: LineCommand
    let shortcut: KeyboardShortcut?
    let model: WindowModel?

    init(_ title: LocalizedStringKey, _ command: LineCommand, _ shortcut: KeyboardShortcut?, model: WindowModel?) {
        self.title = title
        self.command = command
        self.shortcut = shortcut
        self.model = model
    }

    var body: some View {
        let document = model?.selectedDocument
        let isReady = document?.state == .ready
        Button(title) {
            // A search field may have the keyboard while a file is selected.
            guard let textView = document?.editor?.textView, textView.window?.firstResponder === textView else { return NSSound.beep() }
            textView.run(command)
        }
        .keyboardShortcut(isReady ? shortcut : nil)
        .disabled(!isReady)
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
            Toggle("Wrap Lines", isOn: Binding { model?.preferences.wrap == true } set: { _ in model?.toggle(\.wrap) })
                .keyboardShortcut("z", modifiers: .option)
                .disabled(model == nil)
            Toggle("Sticky Scroll", isOn: Binding { model?.preferences.stickyScroll == true } set: { _ in model?.toggle(\.stickyScroll) })
                .disabled(model == nil)
            Toggle("Indent Guides", isOn: Binding { model?.preferences.indentGuides == true } set: { _ in model?.toggle(\.indentGuides) })
                .disabled(model == nil)
            Toggle("Blame", isOn: Binding { model?.preferences.blame == true } set: { _ in model?.toggle(\.blame) })
                .disabled(model == nil)
            Toggle("Hidden Files", isOn: Binding { model?.preferences.showHidden == true } set: { _ in model?.toggle(\.showHidden) })
                .keyboardShortcut(".", modifiers: [.command, .shift])
                .disabled(model == nil)

            Menu("Folding") {
                Button("Fold") { model?.selectedDocument?.editor?.fold(true) }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                Button("Unfold") { model?.selectedDocument?.editor?.fold(false) }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                Button("Fold All") { model?.selectedDocument?.editor?.foldAll(true) }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option, .shift])
                Button("Unfold All") { model?.selectedDocument?.editor?.foldAll(false) }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .option, .shift])
            }
            .disabled(model?.selectedDocument == nil)

            Menu("Settings Files") {
                Button("Project Settings") { model?.openSettingsFile("settings.json", ofProject: true) }
                Button("Project Snippets") { model?.openSettingsFile("snippets.json", ofProject: true) }
                Button("My Snippets") { model?.openSettingsFile("snippets.json", ofProject: false) }
            }
            .disabled(model?.folder == nil)

            Divider()

            Button("Command Palette…") { model?.showCommandPalette() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(model == nil)

            Button(model?.selected?.terminal == nil ? "Go to Terminal" : "Go to Editor") {
                model?.switchToTerminal()
            }
            .keyboardShortcut("`", modifiers: .control)
            .disabled(model == nil)

            Button("Git") { model?.openGit() }
                .keyboardShortcut("g", modifiers: [.control, .command])
                .disabled(model?.folder == nil)

            Divider()

            Button("Split Right") { model?.split(.right) }
                .keyboardShortcut("\\", modifiers: .command, localization: .custom)
                .disabled(model == nil)
            Button("Split Down") { model?.split(.bottom) }
                .keyboardShortcut("\\", modifiers: [.command, .shift], localization: .custom)
                .disabled(model == nil)
            Button("Split Left") { model?.split(.left) }
                .disabled(model == nil)
            Button("Split Up") { model?.split(.top) }
                .disabled(model == nil)
            Button(model?.zoomedPaneID == nil ? "Zoom Pane" : "Show All Panes") { model?.toggleZoom() }
                .keyboardShortcut(.return, modifiers: [.control, .command])
                .disabled((model?.paneCount ?? 1) < 2)

            Menu("Focus Pane") {
                Button("Left") { model?.focusPane(.left) }
                    .keyboardShortcut(.leftArrow, modifiers: [.control, .command])
                Button("Right") { model?.focusPane(.right) }
                    .keyboardShortcut(.rightArrow, modifiers: [.control, .command])
                Button("Up") { model?.focusPane(.top) }
                    .keyboardShortcut(.upArrow, modifiers: [.control, .command])
                Button("Down") { model?.focusPane(.bottom) }
                    .keyboardShortcut(.downArrow, modifiers: [.control, .command])
            }
            .disabled((model?.paneCount ?? 1) < 2)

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
            Button("Next Problem") { model?.goToProblem(forward: true) }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF8FunctionKey)!)), modifiers: [])
                .disabled(model?.documents.isEmpty != false)
            Button("Previous Problem") { model?.goToProblem(forward: false) }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF8FunctionKey)!)), modifiers: .shift)
                .disabled(model?.documents.isEmpty != false)
            Button("Next Change") { model?.goToChange(forward: true) }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF8FunctionKey)!)), modifiers: .option)
                .disabled(model?.selectedDocument == nil)
            Button("Previous Change") { model?.goToChange(forward: false) }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF8FunctionKey)!)), modifiers: [.option, .shift])
                .disabled(model?.selectedDocument == nil)
            Button("Check Project") {
                model?.show(.problems)
                model?.checkProject()
            }
            .disabled(model?.folder == nil)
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

    private var isModelfile: Bool { model?.selectedDocument?.language == .modelfile }

    var body: some Commands {
        CommandMenu("Run") {
            Button(isModelfile ? "Create and Run Model" : "Run File") { model?.runSelected() }
                .keyboardShortcut("r")
                .disabled(model?.canRun != true)
            Button(isModelfile ? "Create Model" : "Run Selection or Line") { model?.runSelection() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model?.canRun != true)
            Button("Run Command…") { model?.showRunPanel() }
                .keyboardShortcut("k")
                .disabled(model == nil)
            Button("Stop") { model?.run.stop() }
                .keyboardShortcut(".", modifiers: [.command, .control])
                .disabled(model?.run.isRunning != true)
            Divider()
            Button("Run File in Terminal") { model?.runSelectedInTerminal() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(model?.canRun != true)
            Button("Run All Tests") { model?.runTests() }
                .keyboardShortcut("u")
                .disabled(model?.folder == nil)
            Button("Run Tests in File") { model?.runTests(file: true) }
                .keyboardShortcut("u", modifiers: [.command, .option])
                .disabled(![.python, .javascript, .typescript, .tsx].contains(model?.selectedDocument?.language))
            Button("Run Test at Cursor") { model?.runTests(atCursor: true) }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(![.python, .javascript, .typescript, .tsx].contains(model?.selectedDocument?.language))
            Menu("Python Environment") {
                Toggle("Nearest to Each File", isOn: Binding {
                    model?.pythonEnvironment == nil
                } set: { _ in model?.choosePythonEnvironment(nil) })
                ForEach(model?.pythonEnvironments ?? [], id: \.self) { environment in
                    Toggle(environment.lastPathComponent, isOn: Binding {
                        model?.pythonEnvironment == environment
                    } set: { _ in model?.choosePythonEnvironment(environment) })
                }
            }
            .disabled(model?.folder == nil)
            Toggle("Format Python on Save", isOn: Binding {
                EditorSettings.shared.user.formatPythonOnSave ?? false
            } set: { EditorSettings.shared.user.formatPythonOnSave = $0 })
            Divider()
            Toggle("Format Web Files on Save", isOn: Binding {
                EditorSettings.shared.user.formatWebOnSave ?? false
            } set: { model?.setFormatsWebOnSave($0) })
            Menu("Package Scripts") {
                ForEach(model?.packageScripts ?? []) { package in
                    Section(package.folder.lastPathComponent) {
                        ForEach(package.scripts) { script in
                            Button(script.name) { model?.run(script, of: package) }
                        }
                    }
                }
            }
            .disabled(model?.packageScripts.isEmpty != false)
            Button("Preview This") { model?.previewSelection() }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(model?.canPreview != true)
            Button("Show Markdown Source") { model?.toggleMarkdownSource() }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(model?.isMarkdownSelected != true)
            Button("Open API Schema…") { model?.askForAPI() }
                .disabled(model?.folder == nil)
            Button("New Agent Terminal") { model?.newAgentTerminal() }
                .keyboardShortcut("t", modifiers: [.command, .control])
                .disabled(model == nil)
            Button("Find Tests That Never Run") { model?.findUnrunTests() }
                .disabled(model?.folder == nil)
            Button("Chat with a Model") { model?.openChat() }
                .keyboardShortcut("i", modifiers: [.command, .control])
                .disabled(model == nil)
            Button("Show What’s Running") { model?.openRunning() }
                .disabled(model == nil)
            Divider()
            Button("Make Script Executable") {
                if let url = model?.selectedDocument?.url { model?.makeExecutable(url) }
            }
            .disabled(model?.selectedDocument?.language != .shell)
        }
    }
}

/// Tabs menu: moving between tabs.
struct TabCommands: Commands {
    @FocusedValue(WindowModel.self) private var model

    var body: some Commands {
        CommandMenu("Tabs") {
            let count = model?.activePane.tabs.count ?? 0
            Button("Recently Used Tab") {
                model?.switchTab()
                model?.endSwitchingTabs()
            }
            .disabled(count < 1)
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
