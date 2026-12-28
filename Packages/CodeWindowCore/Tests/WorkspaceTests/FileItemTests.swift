import Foundation
import Testing
import Workspace

/// Each test gets its own temporary folder, removed afterwards.
final class FileItemTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "FileItemTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private func addFile(_ name: String) throws {
        try Data().write(to: folder.appending(path: name))
    }

    private func addFolder(_ name: String) throws {
        try FileManager.default.createDirectory(
            at: folder.appending(path: name), withIntermediateDirectories: true)
    }

    @Test func foldersComeFirstThenNamesInFinderOrder() throws {
        for name in ["file10.py", "file2.py", "App.tsx"] { try addFile(name) }
        try addFolder("src")

        let names = try FileItem.contents(of: folder).map(\.name)
        #expect(names == ["src", "App.tsx", "file2.py", "file10.py"])
    }

    @Test func hidesClutterButKeepsOtherDotfiles() throws {
        for name in [".git", "node_modules", "__pycache__"] { try addFolder(name) }
        for name in [".DS_Store", ".env"] { try addFile(name) }

        #expect(try FileItem.contents(of: folder).map(\.name) == [".env"])
        #expect(try FileItem.contents(of: folder, hiding: []).count == 5)
    }

    @Test func linkToFolderIsNotAFolder() throws {
        try FileManager.default.createSymbolicLink(
            at: folder.appending(path: "loop"), withDestinationURL: folder)

        let item = try #require(try FileItem.contents(of: folder).first)
        #expect(item.name == "loop")
        #expect(!item.isDirectory)
    }

    @Test func missingFolderThrows() {
        #expect(throws: (any Error).self) {
            try FileItem.contents(of: self.folder.appending(path: "missing"))
        }
    }
}
