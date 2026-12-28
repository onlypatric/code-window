import Foundation
import Workspace

/// Folders the person said they trust. Nothing from a project may run in a
/// folder that isn't in here.
enum TrustedFolders {
    private static let key = "trustedFolders"

    static func contains(_ folder: URL) -> Bool {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).contains { folder.isInside(URL(filePath: $0)) }
    }

    static func add(_ folder: URL) {
        guard !contains(folder) else { return }
        let folders = UserDefaults.standard.stringArray(forKey: key) ?? []
        UserDefaults.standard.set(folders + [folder.plainPath], forKey: key)
    }
}
