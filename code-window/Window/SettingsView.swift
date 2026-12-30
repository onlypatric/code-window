import AppKit
import SwiftUI
import Workspace

/// ⌘, : what you like, for every project.
struct SettingsView: View {
    var body: some View {
        TabView {
            SwiftUI.Tab("Editor", systemImage: "curlybraces") { EditorPane() }
            SwiftUI.Tab("Saving", systemImage: "square.and.arrow.down") { SavingPane() }
            SwiftUI.Tab("Models", systemImage: "bubble.left.and.text.bubble.right") { ModelsPane() }
            SwiftUI.Tab("Shortcuts", systemImage: "keyboard") { ShortcutsPane() }
        }
        .scenePadding()
        .frame(width: 480, height: 460)
    }
}

private extension EditorSettings {
    /// One setting, as a control wants it.
    func binding<Value>(_ key: WritableKeyPath<Preferences, Value?>) -> Binding<Value> {
        Binding { self.user[keyPath: key] ?? Self.defaults[keyPath: key]! } set: { self.user[keyPath: key] = $0 }
    }
}

private struct EditorPane: View {
    var body: some View {
        @Bindable var settings = EditorSettings.shared
        Form {
            Picker("Theme", selection: $settings.theme) {
                ForEach(SyntaxTheme.Name.allCases) { Text(verbatim: $0.title).tag($0) }
            }
            Picker("Font", selection: $settings.fontName) {
                Text("SF Mono").tag("")
                ForEach(EditorSettings.fontFamilies, id: \.self) { Text(verbatim: $0).tag($0) }
            }
            Stepper("Size: \(Int(settings.fontSize))", value: Binding { settings.fontSize } set: { settings.setFontSize($0) }, in: 8...36)
            Picker("Tab width", selection: settings.binding(\.tabWidth)) {
                ForEach([2, 4, 8], id: \.self) { Text(verbatim: "\($0)").tag($0) }
            }
            Toggle("Indent with spaces", isOn: settings.binding(\.insertSpaces))
            Toggle("Wrap long lines", isOn: settings.binding(\.wrap))
            Toggle("Indent guides", isOn: settings.binding(\.indentGuides))
            Toggle("Sticky scroll", isOn: settings.binding(\.stickyScroll))
            Toggle("Blame on the current line", isOn: settings.binding(\.blame))
            Toggle("Show hidden files", isOn: settings.binding(\.showHidden))
        }
        .formStyle(.grouped)
    }
}

private struct SavingPane: View {
    @AppStorage("saveOnLeaving") private var savesOnLeaving = false

    var body: some View {
        let settings = EditorSettings.shared
        Form {
            Toggle("Save when switching to another app", isOn: $savesOnLeaving)
            Toggle("Trim trailing spaces", isOn: settings.binding(\.trimOnSave))
            Toggle("End with a newline", isOn: settings.binding(\.finalNewline))
            Toggle("Format Python with Ruff", isOn: settings.binding(\.formatPythonOnSave))
            Toggle("Format web files with Prettier", isOn: settings.binding(\.formatWebOnSave))
        }
        .formStyle(.grouped)
    }
}

private struct ShortcutsPane: View {
    @State private var commands: [(name: String, menus: String, shortcut: String)] = []
    @State private var query = ""
    @State private var recording: String?
    @State private var monitor: Any?

    var body: some View {
        let bindings = KeyBindings.shared
        VStack {
            TextField("Search", text: $query).textFieldStyle(.roundedBorder)
            List(commands.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }, id: \.name) { command in
                HStack {
                    Text(verbatim: command.name)
                    Text(verbatim: command.menus).foregroundStyle(.tertiary)
                    Spacer()
                    Button(recording == command.name ? "Press keys…" : bindings.custom[command.name]?.title ?? (command.shortcut.isEmpty ? "–" : command.shortcut)) {
                        record(command.name)
                    }
                    .buttonStyle(.borderless)
                    if bindings.custom[command.name] != nil {
                        Button("Reset", systemImage: "arrow.uturn.backward") { bindings.set(nil, for: command.name) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
        .onAppear {
            var seen: Set<String> = []
            commands = MenuCommand.all().filter { seen.insert($0.name).inserted }.map { ($0.name, $0.menus, $0.shortcut) }
        }
        .onDisappear { stop() }
    }

    private func record(_ name: String) {
        stop()
        recording = name
        KeyBindings.shared.isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode != 53, let shortcut = KeyBindings.Shortcut(event) { KeyBindings.shared.set(shortcut, for: name) }
            // A plain letter is ignored; Escape gives up.
            else if event.keyCode != 53 { return nil }
            stop()
            return nil
        }
    }

    private func stop() {
        recording = nil
        KeyBindings.shared.isRecording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
