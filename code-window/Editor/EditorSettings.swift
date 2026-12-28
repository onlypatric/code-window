import AppKit
import Observation

/// Preferences for every editor.
@Observable
final class EditorSettings {
    static let shared = EditorSettings()

    static let defaultFontSize: CGFloat = 13
    private static let fontSizeKey = "codeFontSize"

    private(set) var fontSize: CGFloat

    var font: NSFont { .monospacedSystemFont(ofSize: fontSize, weight: .regular) }

    private init() {
        let saved = UserDefaults.standard.double(forKey: Self.fontSizeKey)
        fontSize = saved > 0 ? saved : Self.defaultFontSize
    }

    func setFontSize(_ size: CGFloat) {
        fontSize = min(max(size, 8), 36)
        UserDefaults.standard.set(fontSize, forKey: Self.fontSizeKey)
        for document in WindowModel.all.flatMap(\.tabs) { document.editor?.apply(font: font) }
    }
}
