import Foundation
import Workspace

/// The folders opened before, the latest first.
enum RecentFolders {
    private static let key = "recentFolders"

    static var all: [URL] {
        (UserDefaults.standard.stringArray(forKey: key) ?? [])
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    static func add(_ folder: URL) {
        var paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        paths.removeAll { $0 == folder.plainPath }
        paths.insert(folder.plainPath, at: 0)
        UserDefaults.standard.set(Array(paths.prefix(20)), forKey: key)
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}
