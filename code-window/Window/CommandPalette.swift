import AppKit
import SwiftUI
import Workspace

/// One command from the menu bar.
struct MenuCommand: Identifiable {
    /// The menus it's in and its title, separated by slashes.
    let id: String
    var shortcut = ""
    var item: NSMenuItem?
    /// Instead of a menu item, for lists such as recent folders.
    var action: (() -> Void)?

    var name: String { String(id[id.index(after: id.lastIndex(of: "/") ?? id.startIndex)...]) }
    var menus: String { id.split(separator: "/").dropLast().joined(separator: " › ") }

    func perform() {
        if let action { return action() }
        guard let item, let menu = item.menu else { return }
        menu.performActionForItem(at: menu.index(of: item))
    }

    /// Every command that can be used right now. The menu bar is the list, so
    /// a new command appears here without being added twice.
    static func all() -> [MenuCommand] {
        var commands: [MenuCommand] = []
        var seen: Set<String> = []
        func walk(_ menu: NSMenu, _ path: String) {
            // SwiftUI fills and enables its menus when they're about to open.
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
            for item in menu.items where !item.isSeparatorItem && !item.isHidden {
                if let submenu = item.submenu {
                    walk(submenu, path + item.title + "/")
                } else if item.isEnabled, item.action != nil, !item.title.isEmpty, seen.insert(path + item.title).inserted {
                    commands.append(MenuCommand(id: path + item.title, shortcut: shortcut(of: item), item: item))
                }
            }
        }
        // The first menu is Apple's own.
        for item in NSApp.mainMenu?.items.dropFirst() ?? [] {
            if let submenu = item.submenu { walk(submenu, item.title + "/") }
        }
        return commands
    }

    private static func shortcut(of item: NSMenuItem) -> String {
        guard let key = item.keyEquivalent.unicodeScalars.first else { return "" }
        let names: [Int: String] = [
            NSUpArrowFunctionKey: "↑", NSDownArrowFunctionKey: "↓", NSLeftArrowFunctionKey: "←", NSRightArrowFunctionKey: "→",
            NSF8FunctionKey: "F8", 13: "↩", 32: "Space", 9: "⇥", 27: "⎋",
        ]
        let flags = item.keyEquivalentModifierMask
        var text = ""
        for (flag, symbol) in [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")] where flags.contains(flag) {
            text += symbol
        }
        return text + (names[Int(key.value)] ?? item.keyEquivalent.uppercased())
    }
}

/// Runs any command by typing a few letters of it.
struct CommandPalette: View {
    let model: WindowModel
    let commands: [MenuCommand]

    @State private var query = ""
    @State private var selection = 0
    @FocusState private var isFocused: Bool

    private var found: [MenuCommand] {
        guard !query.isEmpty else { return commands }
        let byPath = Dictionary(commands.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return FileIndex(paths: commands.map(\.id)).matches(for: query).compactMap { byPath[$0.path] }
    }

    var body: some View {
        let found = found
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "command")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Search", text: $query)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit { if found.indices.contains(selection) { run(found[selection]) } }
                    .onKeyPress(.downArrow) { move(1, in: found.count) }
                    .onKeyPress(.upArrow) { move(-1, in: found.count) }
                    .onKeyPress(.escape) { close(); return .handled }
            }
            .font(.title2)
            .padding(14)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(found.enumerated()), id: \.element.id) { position, command in
                            row(command, isSelected: position == selection)
                                .onTapGesture { run(command) }
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 360)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: selection) { _, new in if found.indices.contains(new) { proxy.scrollTo(found[new].id) } }
            }
        }
        .frame(width: 600)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .shadow(color: .black.opacity(0.2), radius: 20, y: 8)
        .onAppear { isFocused = true }
        .onChange(of: isFocused) { old, new in if old, !new { model.palette = nil } }
        .onChange(of: query) { selection = 0 }
    }

    private func row(_ command: MenuCommand, isSelected: Bool) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: command.name)
            Text(verbatim: command.menus).foregroundStyle(.tertiary)
            Spacer(minLength: 12)
            Text(verbatim: command.shortcut).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(isSelected ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 10))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func move(_ offset: Int, in count: Int) -> KeyPress.Result {
        if count > 0 { selection = min(max(selection + offset, 0), count - 1) }
        return .handled
    }

    /// Back to the tab, so the command acts there.
    private func close() {
        model.palette = nil
        if let tab = model.selected { model.activate(tab) }
    }

    private func run(_ command: MenuCommand) {
        close()
        Task { command.perform() }
    }
}
