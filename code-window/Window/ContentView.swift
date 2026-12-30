import GitClient
import SwiftUI
import Workspace

extension EnvironmentValues {
    /// Asks for a folder and shows it in this window, or in a new one if this
    /// window already has a folder.
    @Entry var openFolder = OpenFolderAction()
}

struct OpenFolderAction {
    var window: Binding<URL?>?
    var openWindow: OpenWindowAction?

    func callAsFunction() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = String(localized: "Open")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url)
    }

    func open(_ url: URL) {
        let url = URL(filePath: url.plainPath, directoryHint: .isDirectory)
        if let window, window.wrappedValue == nil {
            window.wrappedValue = url
        } else {
            openWindow?(value: url)
        }
    }
}

/// One window: the sidebar, and the tabs beside it.
struct ContentView: View {
    @Binding var folder: URL?
    @State private var model = WindowModel()
    @Environment(\.openWindow) private var openWindow

    /// Only the first window of a launch goes back to the last folder.
    private static var hasLaunched = false

    /// Whether the first window is still on its way back to the last folder.
    static var isAboutToReopen: Bool {
        !hasLaunched && UserDefaults.standard.string(forKey: "lastFolder").map { FileManager.default.fileExists(atPath: $0) } == true
    }

    private func reopenLastFolder() {
        defer { Self.hasLaunched = true }
        guard !Self.hasLaunched, folder == nil, ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1",
              let path = UserDefaults.standard.string(forKey: "lastFolder"), FileManager.default.fileExists(atPath: path)
        else { return }
        folder = URL(filePath: path, directoryHint: .isDirectory)
    }

    var body: some View {
        let openFolder = OpenFolderAction(window: $folder, openWindow: openWindow)
        NavigationSplitView(columnVisibility: $model.columnVisibility) {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 400)
        } detail: {
            VStack(spacing: 0) {
                EditorArea(model: model)
                    .frame(minHeight: 150)
                if model.run.isVisible { RunPanel(window: model, model: model.run) }
            }
            .frame(minWidth: 400, minHeight: 250)
        }
        .overlay(alignment: .bottom) { MemoryNotice(model: model) }
        .task { await model.watchMemory() }
        .background { TabSwitchKeys(model: model) }
        .navigationTitle(model.title)
        .toolbar {
            if let remote = model.remote {
                ToolbarItem { RemoteButton(window: model, remote: remote) }
            }
            WindowToolbar(model: model)
        }
        .overlay(alignment: .top) {
            if model.isOpenQuicklyVisible, let folder = model.folder {
                OpenQuickly(model: model, folder: folder)
                    .padding(.top, 40)
            }
        }
        .overlay(alignment: .top) {
            if let commands = model.palette {
                CommandPalette(model: model, commands: commands)
                    .padding(.top, 40)
            }
        }
        .modifier(WindowDialogs(model: model))
        .environment(\.openFolder, openFolder)
        .focusedSceneValue(model)
        .focusedSceneValue(\.openFolder, openFolder)
        .task(id: folder) { await model.follow(folder) }
        .onAppear { LaunchTiming.mark("window") }
        .task { reopenLastFolder() }
        .onAppear { model.openProject = { openFolder.open($0) } }
        .background { PaneClickMonitor(model: model) }
        .onDisappear { model.windowDidClose() }
    }
}

extension FocusedValues {
    @Entry var openFolder: OpenFolderAction?
}

/// A click anywhere in a pane makes it the active one, whatever is in it.
private struct PaneClickMonitor: View {
    let model: WindowModel
    @State private var monitor: Any?

    var body: some View {
        Color.clear
            .onAppear {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak model] event in
                    if let model, let window = event.window,
                       let id = model.anchors.pane(at: event.locationInWindow, in: window),
                       id != model.activePaneID, let pane = model.panes[id] {
                        model.activate(pane)
                    }
                    return event
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}

private struct WindowToolbar: ToolbarContent {
    @Bindable var model: WindowModel

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("Back", systemImage: "chevron.left") { model.goBack() }
                .disabled(model.history.back.isEmpty)
            Button("Forward", systemImage: "chevron.right") { model.goForward() }
                .disabled(model.history.forward.isEmpty)
        }
        if model.folder != nil, !model.isTrusted {
            ToolbarItem(placement: .primaryAction) {
                Button("Trust Folder", systemImage: "lock.shield") { model.isAskingForTrust = true }
                    .help("Trust Folder")
            }
        }
        ToolbarItem(placement: .primaryAction) { ProblemButton(model: model) }
        ToolbarItem(placement: .primaryAction) {
            if model.run.isRunning {
                Button("Stop", systemImage: "stop.fill") { model.run.stop() }
                    .help("Stop (⌃⌘.)")
            } else if model.canRun {
                Button("Run File", systemImage: "play.fill") { model.runSelected() }
                    .help("Run File (⌘R)")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Run Command", systemImage: "bolt") { model.showRunPanel() }
                .help("Run Bash or Python (⌘K)")
        }
        if model.folder != nil {
            ToolbarItem(placement: .primaryAction) { GitButton(model: model) }
        }
        if !model.packageScripts.isEmpty {
            ToolbarItem(placement: .primaryAction) {
                Menu("Scripts", systemImage: "shippingbox") {
                    ForEach(model.packageScripts) { package in
                        Section(package.folder.lastPathComponent) {
                            ForEach(package.scripts) { script in
                                Button(script.name) { model.run(script, of: package) }
                            }
                        }
                    }
                }
                .help("Run a package.json script")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Preview", systemImage: "eye") { model.previewSelection() }
                .help("Preview This (⌥⌘P)")
                .disabled(!model.canPreview)
        }
        ToolbarItem(placement: .primaryAction) {
            Button("What’s Running", systemImage: "gauge.with.dots.needle.33percent") { model.openRunning() }
                .help("What’s running and the memory it uses")
        }
        ToolbarItem(placement: .primaryAction) {
            // A click is a terminal; holding or the arrow offers the rest.
            Menu {
                Button("New Terminal") { model.newTerminal() }
                Button("New Agent Terminal") { model.newAgentTerminal() }
                Button("Chat with a Model") { model.openChat() }
            } label: {
                Label("New Terminal", systemImage: "terminal")
            } primaryAction: {
                model.newTerminal()
            }
            .help("New Terminal (⌘T), Agent (⌃⌘T) or Chat (⌃⌘I)")
        }
    }
}

/// How many errors and warnings the open files have, while they have any.
private struct ProblemButton: View {
    let model: WindowModel

    var body: some View {
        let (errors, warnings) = model.problemCounts
        if errors + warnings > 0 {
            Button { model.show(.problems) } label: {
                HStack(spacing: 8) {
                    if errors > 0 { count(errors, "xmark.octagon.fill", .red) }
                    if warnings > 0 { count(warnings, "exclamationmark.triangle.fill", .yellow) }
                }
            }
            .help("Show Problems (F8 goes to the next)")
            .accessibilityLabel("\(errors) errors, \(warnings) warnings")
        }
    }

    private func count(_ number: Int, _ symbol: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(number, format: .number).monospacedDigit()
        }
    }
}

/// The branch, and how many commits wait to be pushed or fetched.
private struct GitButton: View {
    let model: WindowModel

    var body: some View {
        let state = model.git?.phase == .ready ? model.git?.state : nil
        Button { model.openGit() } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.triangle.branch")
                Text(verbatim: state?.branch ?? "Git")
                    .lineLimit(1)
                    .frame(maxWidth: 160)
                    .fixedSize()
                if let ahead = state?.ahead, ahead > 0 { Text(verbatim: "↑\(ahead)").monospacedDigit() }
                if let behind = state?.behind, behind > 0 { Text(verbatim: "↓\(behind)").monospacedDigit() }
            }
        }
        .help("Git (⌃⌘G)")
    }
}

/// The questions and messages a window can show.
private struct WindowDialogs: ViewModifier {
    @Bindable var model: WindowModel

    func body(content: Content) -> some View {
        content
            .alert("Trust “\(model.title)”?", isPresented: $model.isAskingForTrust) {
                Button("Trust") { model.answerTrust(true) }
                Button("Don’t Trust", role: .cancel) { model.answerTrust(false) }
            } message: {
                Text("Needed for the terminal and Git. They can run code from this folder.")
            }
            .alert(closingTitle, isPresented: isPresented($model.closing), presenting: model.closing) { tab in
                switch tab {
                case .file(let document):
                    Button("Save") {
                        if model.save(document) { model.close(tab) }
                    }
                    Button("Don’t Save", role: .destructive) { model.close(tab) }
                case .mirror, .terminal, .git, .preview, .running, .api, .chat:
                    Button("Close", role: .destructive) { model.close(tab) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .modifier(ConflictAlert(model: model))
            .alert("Error", isPresented: isPresented($model.errorMessage),
                   presenting: model.errorMessage) { _ in
                Button("OK") {}
            } message: { message in
                Text(verbatim: message)
            }
            .alert(
                trashTitle, isPresented: isPresented($model.trashing), presenting: model.trashing
            ) { urls in
                Button("Move to Trash", role: .destructive) { model.moveToTrash(urls) }
                Button("Cancel", role: .cancel) {}
            } message: { urls in
                Text(verbatim: trashMessage(urls))
            }
            .modifier(RenameAlert(model: model))
            .dismissalConfirmationDialog(
                model.hasUnsavedChanges ? "Close without saving?" : "Close and stop running commands?",
                shouldPresent: model.hasUnsavedChanges || model.hasRunningCommands
            ) {
                Button(model.hasUnsavedChanges ? "Close Without Saving" : "Close", role: .destructive) {}
                Button("Cancel", role: .cancel) {}
            }
    }

    private var trashTitle: Text {
        let urls = model.trashing ?? []
        return urls.count == 1 ? Text("Move “\(urls[0].lastPathComponent)” to the Trash?") : Text("Move \(urls.count) items to the Trash?")
    }

    /// Names what goes, so a slip of ⇧ is noticed.
    private func trashMessage(_ urls: [URL]) -> String {
        let back = String(localized: "Everything can be put back from the Trash.")
        guard urls.count > 1 else { return back }
        var names = urls.prefix(6).map(\.lastPathComponent)
        if urls.count > names.count { names.append(String(localized: "and \(urls.count - names.count) more")) }
        return names.joined(separator: "\n") + "\n\n" + back
    }

    private var closingTitle: Text {
        let name = model.closing?.name ?? ""
        return model.closing?.terminal == nil ? Text("Save changes to “\(name)”?") : Text("Stop “\(name)” and close?")
    }

    private func isPresented<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding { value.wrappedValue != nil } set: { if !$0 { value.wrappedValue = nil } }
    }
}

private struct RenameAlert: ViewModifier {
    @Bindable var model: WindowModel
    @State private var name = ""

    func body(content: Content) -> some View {
        content.alert(
            "Rename “\(model.renameRequest?.name ?? "")”",
            isPresented: Binding { model.renameRequest != nil } set: { if !$0 { model.renameRequest = nil } },
            presenting: model.renameRequest
        ) { request in
            TextField("Name", text: $name)
            Button("Rename") { model.rename(request, to: name.trimmingCharacters(in: .whitespaces)) }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: model.renameRequest?.id) { name = model.renameRequest?.name ?? "" }
    }
}

private struct ConflictAlert: ViewModifier {
    let model: WindowModel

    func body(content: Content) -> some View {
        let document = model.selectedDocument
        content.alert(
            "“\(document?.name ?? "")” changed on disk",
            isPresented: Binding { document?.hasConflict ?? false } set: { document?.hasConflict = $0 },
            presenting: document
        ) { document in
            Button("Overwrite", role: .destructive) { model.save(document, overwriting: true) }
            Button("Reload") { Task { await document.revert() } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Another program changed this file.")
        }
    }
}

#Preview("Empty Window") {
    ContentView(folder: .constant(nil))
        .frame(width: 1000, height: 650)
}

#Preview("This Project") {
    ContentView(folder: .constant(URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()))
        .frame(width: 1000, height: 650)
}

/// Says once that there's a way to see and stop what's using memory.
private struct MemoryNotice: View {
    let model: WindowModel

    var body: some View {
        if let size = model.memoryNotice {
            HStack(spacing: 12) {
                Text("Using \(Int64(size).formatted(.byteCount(style: .memory)))")
                Button("Show") { model.openRunning() }
                Button("Not Now") { model.dismissMemoryNotice(forever: false) }
                Button("Don’t Tell Me Again") { model.dismissMemoryNotice(forever: true) }
            }
            .font(.callout)
            .controlSize(.small)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .glassEffect(.regular, in: .capsule)
            .padding(.bottom, 14)
        }
    }
}

/// ⌃Tab and ⌃⇧Tab, which need to know when Control comes up again.
private struct TabSwitchKeys: NSViewRepresentable {
    let model: WindowModel

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) { view.model = model }

    final class Watcher: NSView {
        weak var model: WindowModel?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
                guard let self, let model, event.window === window else { return event }
                if event.type == .flagsChanged {
                    if !event.modifierFlags.contains(.control) { model.endSwitchingTabs() }
                } else if event.keyCode == 48, event.modifierFlags.contains(.control) {
                    model.switchTab(backwards: event.modifierFlags.contains(.shift))
                    return nil
                }
                return event
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

private struct RemoteButton: View {
    let window: WindowModel
    let remote: RemoteModel

    var body: some View {
        Menu {
            Text(verbatim: "\(remote.project.host):\(remote.project.path)")
            if let failure = remote.failure { Text(verbatim: failure) }
            Button("Refresh from Server") { remote.refresh() }
            Button("Terminal on Server") { window.newTerminal() }
            if !remote.conflicts.isEmpty {
                Section("Changed on Both Sides") {
                    ForEach(remote.conflicts, id: \.self) { path in
                        Menu {
                            Button("Keep Mine") { remote.settle(path, keepingMine: true) }
                            Button("Take the Server’s") { remote.settle(path, keepingMine: false) }
                        } label: {
                            Text(verbatim: path)
                        }
                    }
                }
            }
        } label: {
            Label(remote.project.host, systemImage: remote.failure != nil || !remote.conflicts.isEmpty
                  ? "exclamationmark.icloud" : remote.isSyncing ? "arrow.triangle.2.circlepath.icloud" : "checkmark.icloud")
        }
        .help(remote.failure ?? "Exchanging changes with \(remote.project.host)")
    }
}
