import AppKit
import Observation
import SwiftTerm
import Workspace

/// What you've chosen, for every project. A project's own files can override
/// how files are written; see `Preferences`.
@Observable
final class EditorSettings {
    static let shared = EditorSettings()

    static let defaultFontSize: CGFloat = 13
    private static let fontSizeKey = "codeFontSize"
    private static let fontKey = "codeFont"
    private static let preferencesKey = "preferences"
    private static let themeKey = "theme"

    /// Where nothing says otherwise.
    static let defaults: Preferences = {
        var values = Preferences()
        values.tabWidth = 4
        values.insertSpaces = true
        values.wrap = false
        values.indentGuides = true
        values.stickyScroll = true
        values.blame = true
        values.showHidden = false
        values.trimOnSave = true
        values.finalNewline = true
        values.formatPythonOnSave = false
        values.formatWebOnSave = false
        return values
    }()

    private(set) var fontSize: CGFloat
    /// Empty for the system's monospaced font.
    var fontName: String { didSet { UserDefaults.standard.set(fontName, forKey: Self.fontKey); applyFont() } }
    var theme: SyntaxTheme.Name {
        didSet {
            UserDefaults.standard.set(theme.rawValue, forKey: Self.themeKey)
            SyntaxTheme.current = theme
            WindowModel.all.forEach { $0.themeDidChange() }
        }
    }
    var user: Preferences {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(user), forKey: Self.preferencesKey)
            WindowModel.all.forEach { $0.applyPreferences() }
        }
    }

    var font: NSFont {
        if !fontName.isEmpty, let font = NSFontManager.shared.font(withFamily: fontName, traits: [], weight: 5, size: fontSize) { return font }
        return .monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    /// The installed families whose letters are all the same width.
    static var fontFamilies: [String] {
        let manager = NSFontManager.shared
        let names = manager.availableFontNames(with: .fixedPitchFontMask) ?? []
        return Set(names.compactMap { NSFont(name: $0, size: 12)?.familyName }).filter { !$0.hasPrefix(".") }.sorted()
    }

    private init() {
        let stored = UserDefaults.standard
        let saved = stored.double(forKey: Self.fontSizeKey)
        fontSize = saved > 0 ? saved : Self.defaultFontSize
        fontName = stored.string(forKey: Self.fontKey) ?? ""
        theme = stored.string(forKey: Self.themeKey).flatMap(SyntaxTheme.Name.init) ?? .system
        if let data = stored.data(forKey: Self.preferencesKey), let found = try? JSONDecoder().decode(Preferences.self, from: data) {
            user = found
        } else {
            // What was chosen before there was one place for it.
            var old = Preferences()
            old.trimOnSave = stored.object(forKey: "trimOnSave") as? Bool
            old.formatPythonOnSave = stored.object(forKey: "formatPythonOnSave") as? Bool
            old.formatWebOnSave = stored.object(forKey: "formatWebOnSave") as? Bool
            user = old
        }
        SyntaxTheme.current = theme
    }

    func setFontSize(_ size: CGFloat) {
        fontSize = min(max(size, 8), 36)
        UserDefaults.standard.set(fontSize, forKey: Self.fontSizeKey)
        applyFont()
    }

    private func applyFont() {
        for tab in WindowModel.all.flatMap(\.tabs) {
            switch tab {
            case .file(let document): for editor in document.editors { editor.apply(font: font) }
            case .mirror: break
            case .terminal(let session): session.view.font = font
            case .git, .preview, .running, .api, .chat: break
            }
        }
    }
}
