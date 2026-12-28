import Foundation
import Testing
import Workspace

struct FileItemTests {
    private let folder = try! TemporaryFolder()

    @Test func foldersComeFirstThenNamesInFinderOrder() throws {
        for name in ["file10.py", "file2.py", "App.tsx"] { try folder.addFile(name) }
        try folder.addFolder("src")
        #expect(try folder.names == ["src", "App.tsx", "file2.py", "file10.py"])
    }

    @Test func hidesClutterButKeepsOtherDotfiles() throws {
        for name in [".git", "node_modules", "__pycache__"] { try folder.addFolder(name) }
        for name in [".DS_Store", ".env"] { try folder.addFile(name) }

        #expect(try FileItem.contents(of: folder.url).map(\.name) == [".env"])
        #expect(try folder.names.count == 5)
    }

    @Test func linkToFolderIsNotAFolder() throws {
        try FileManager.default.createSymbolicLink(
            at: folder.url.appending(path: "loop"), withDestinationURL: folder.url)

        let item = try #require(try FileItem.contents(of: folder.url).first)
        #expect(item.name == "loop")
        #expect(!item.isDirectory)
    }

    @Test func missingFolderThrows() {
        #expect(throws: (any Error).self) {
            try FileItem.contents(of: folder.url.appending(path: "missing"))
        }
    }

    @Test func insideIsDecidedByWholeFolderNames() {
        let folder = URL(filePath: "/a/app")
        #expect(URL(filePath: "/a/app/x.js").isInside(folder))
        #expect(folder.isInside(folder))
        #expect(!URL(filePath: "/a/app-old/x.js").isInside(folder))
    }
}
