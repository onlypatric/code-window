import Foundation
import Workspace

/// A folder for one test, removed when the test ends.
final class TemporaryFolder {
    let url: URL

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "CodeWindowTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.resolvedFolder
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func addFile(_ path: String, _ text: String = "") throws -> URL {
        let file = url.appending(path: path, directoryHint: .notDirectory)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        return file
    }

    @discardableResult
    func addFolder(_ path: String) throws -> URL {
        let folder = url.appending(path: path, directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    var names: [String] {
        get throws { try FileItem.contents(of: url, hiding: []).map(\.name) }
    }
}
