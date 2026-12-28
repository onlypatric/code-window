import SwiftUI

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
        if let window, window.wrappedValue == nil {
            window.wrappedValue = url
        } else {
            openWindow?(value: url)
        }
    }
}

/// One window: the sidebar, the editor, and the terminal panel under it.
struct ContentView: View {
    @Binding var folder: URL?
    @State private var model = WindowModel()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let openFolder = OpenFolderAction(window: $folder, openWindow: openWindow)
        NavigationSplitView(columnVisibility: $model.columnVisibility) {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 400)
        } detail: {
            VSplitView {
                EditorArea(model: model)
                    .frame(minHeight: 150)
                    .layoutPriority(1)
                if model.isTerminalVisible {
                    TerminalPanel()
                        .frame(minHeight: 100, idealHeight: 220)
                }
            }
            .frame(minWidth: 400)
        }
        .navigationTitle(model.title)
        .toolbar { WindowToolbar(model: model) }
        .overlay(alignment: .top) {
            if model.isOpenQuicklyVisible, let folder = model.folder {
                OpenQuickly(model: model, folder: folder)
                    .padding(.top, 40)
            }
        }
        .modifier(WindowDialogs(model: model))
        .environment(\.openFolder, openFolder)
        .focusedSceneValue(model)
        .focusedSceneValue(\.openFolder, openFolder)
        .task(id: folder) { await model.follow(folder) }
        .onDisappear { model.windowDidClose() }
    }
}

extension FocusedValues {
    @Entry var openFolder: OpenFolderAction?
}

private struct WindowToolbar: ToolbarContent {
    @Bindable var model: WindowModel

    var body: some ToolbarContent {
        if model.folder != nil, !model.isTrusted {
            ToolbarItem(placement: .primaryAction) {
                Button("Not Trusted", systemImage: "lock.shield") { model.isAskingForTrust = true }
                    .help("Nothing from this folder can run until you trust it")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Toggle(isOn: $model.isTerminalVisible) {
                Label("Terminal", systemImage: "rectangle.bottomthird.inset.filled")
            }
            .help("Show or Hide Terminal (⌃`)")
        }
    }
}

/// The questions and messages a window can show.
private struct WindowDialogs: ViewModifier {
    @Bindable var model: WindowModel

    func body(content: Content) -> some View {
        content
            .alert("Do you trust the files in “\(model.title)”?", isPresented: $model.isAskingForTrust) {
                Button("Trust") { model.trustFolder() }
                Button("Don’t Trust", role: .cancel) {}
            } message: {
                Text("A project can run its own programs through Git, scripts and language tools. If you don’t trust it, you can still browse and edit.")
            }
            .alert("Save changes to “\(model.closing?.name ?? "")”?", isPresented: isPresented($model.closing),
                   presenting: model.closing) { document in
                Button("Save") {
                    if model.save(document) { model.close(document) }
                }
                Button("Don’t Save", role: .destructive) { model.close(document) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Your changes will be lost if you don’t save them.")
            }
            .modifier(ConflictAlert(model: model))
            .alert("Something Went Wrong", isPresented: isPresented($model.errorMessage),
                   presenting: model.errorMessage) { _ in
                Button("OK") {}
            } message: { message in
                Text(verbatim: message)
            }
            .dismissalConfirmationDialog("Close without saving?", shouldPresent: model.hasUnsavedChanges) {
                Button("Close Without Saving", role: .destructive) {}
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Some files in this window have unsaved changes.")
            }
    }

    private func isPresented<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding { value.wrappedValue != nil } set: { if !$0 { value.wrappedValue = nil } }
    }
}

private struct ConflictAlert: ViewModifier {
    let model: WindowModel

    func body(content: Content) -> some View {
        let document = model.selected
        content.alert(
            "“\(document?.name ?? "")” changed on disk",
            isPresented: Binding { document?.hasConflict ?? false } set: { document?.hasConflict = $0 },
            presenting: document
        ) { document in
            Button("Overwrite", role: .destructive) { model.save(document, overwriting: true) }
            Button("Discard My Edits") { Task { await document.revert() } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Another program changed this file after you opened it. Overwriting replaces its changes with yours.")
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
