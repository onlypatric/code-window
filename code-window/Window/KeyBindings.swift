import AppKit
import Observation

/// Your own shortcuts for menu commands, by the command's name.
@Observable
final class KeyBindings {
    static let shared = KeyBindings()
    private static let key = "keyBindings"

    struct Shortcut: Codable, Equatable {
        var key: String
        var modifiers: UInt

        var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

        /// Nil for a press that would only type.
        init?(_ event: NSEvent) {
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !flags.isDisjoint(with: [.command, .control, .option]),
                  let key = event.characters(byApplyingModifiers: [])?.lowercased(), !key.isEmpty else { return nil }
            self.key = key
            modifiers = flags.rawValue
        }

        init(key: String, flags: NSEvent.ModifierFlags) {
            self.key = key
            modifiers = flags.intersection([.command, .option, .control, .shift]).rawValue
        }

        var title: String {
            var text = ""
            for (flag, symbol) in [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")] where flags.contains(flag) {
                text += symbol
            }
            return text + (key == "\r" ? "↩" : key == " " ? "Space" : key.uppercased())
        }
    }

    private(set) var custom: [String: Shortcut]
    /// What the menus had before, to swallow and to put back.
    @ObservationIgnored private var originals: [String: Shortcut?] = [:]
    @ObservationIgnored private var monitors: [Any] = []
    /// While a new shortcut is being pressed, nothing else reacts.
    @ObservationIgnored var isRecording = false

    private init() {
        custom = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: Shortcut].self, from: $0) } ?? [:]
    }

    func set(_ shortcut: Shortcut?, for name: String) {
        custom[name] = shortcut
        UserDefaults.standard.set(try? JSONEncoder().encode(custom), forKey: Self.key)
        apply()
    }

    func start() {
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] in self?.handle($0) ?? $0 }) {
            monitors.append(monitor)
        }
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        }
    }

    /// Shows your shortcuts in the menus.
    func apply() {
        guard !custom.isEmpty || !originals.isEmpty else { return }
        for command in MenuCommand.all() {
            guard let item = command.item else { continue }
            if let mine = custom[command.name] {
                if originals[command.name] == nil {
                    originals[command.name] = item.keyEquivalent.isEmpty ? .some(nil) : Shortcut(key: item.keyEquivalent, flags: item.keyEquivalentModifierMask)
                }
                item.keyEquivalent = mine.key
                item.keyEquivalentModifierMask = mine.flags
            } else if let original = originals.removeValue(forKey: command.name) {
                item.keyEquivalent = original?.key ?? ""
                item.keyEquivalentModifierMask = original?.flags ?? []
            }
        }
    }

    /// The menus act on their own keys, so they only need to have yours, which
    /// they lose when they're rebuilt.
    private func handle(_ event: NSEvent) -> NSEvent? {
        guard !isRecording, !custom.isEmpty, let pressed = Shortcut(event) else { return event }
        apply()
        // Menus don't see an Option key alone while text is being typed.
        if !pressed.flags.contains(.command), !pressed.flags.contains(.control), let name = custom.first(where: { $0.value == pressed })?.key {
            Task { MenuCommand.all().first { $0.name == name }?.perform() }
            return nil
        }
        // The old shortcut of a moved command does nothing.
        let isMoved = !custom.values.contains(pressed) && originals.contains { custom[$0.key] != nil && $0.value == pressed }
        return isMoved ? nil : event
    }
}
