import Foundation
import Testing
import Workspace

struct FileOperationsTests {
    @Test func leavesOutWhatGoesWithItsFolder() {
        let urls = ["/p/a/b.txt", "/p/a", "/p/ab", "/p/a/c/d", "/p/z"].map { URL(filePath: $0) }
        #expect(FileOperations.outermost(urls).map(\.plainPath) == ["/p/a", "/p/ab", "/p/z"])
    }

    private let folder = try! TemporaryFolder()

    @Test func newFilesNeverReplaceOldOnes() throws {
        _ = try FileOperations.createFile(in: folder.url)
        _ = try FileOperations.createFile(in: folder.url)
        _ = try FileOperations.createFolder(in: folder.url)
        #expect(try folder.names == ["untitled folder", "untitled", "untitled 2"])
    }

    @Test func renameMovesTheFile() throws {
        let file = try folder.addFile("a.txt", "hello")
        let renamed = try FileOperations.rename(file, to: " b.txt ")
        #expect(try folder.names == ["b.txt"])
        #expect(try String(contentsOf: renamed, encoding: .utf8) == "hello")
    }

    @Test func renameCanChangeOnlyCase() throws {
        _ = try FileOperations.rename(try folder.addFile("readme"), to: "README")
        #expect(try folder.names == ["README"])
    }

    @Test func renameRefusesTakenAndInvalidNames() throws {
        let file = try folder.addFile("a.txt", "a")
        try folder.addFile("b.txt", "b")
        #expect(throws: FileOperations.Failure.alreadyExists("b.txt")) {
            try FileOperations.rename(file, to: "b.txt")
        }
        for name in ["", "  ", "..", "x/y"] {
            #expect(throws: FileOperations.Failure.self) { try FileOperations.rename(file, to: name) }
        }
        #expect(try folder.names == ["a.txt", "b.txt"])
    }

    @Test func duplicateKeepsTheExtension() throws {
        let file = try folder.addFile("a.txt", "a")
        _ = try FileOperations.duplicate(file)
        _ = try FileOperations.duplicate(file)
        #expect(try Set(folder.names) == ["a.txt", "a copy.txt", "a copy 2.txt"])
    }

    @Test func makeExecutableFollowsReadAccess() throws {
        let file = try folder.addFile("run.sh")
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.plainPath)
        try FileOperations.makeExecutable(file)
        let mode = try FileManager.default.attributesOfItem(atPath: file.plainPath)[.posixPermissions] as? Int
        #expect(mode == 0o750)
    }

    @Test func movesWithoutOverwriting() throws {
        let folder = try TemporaryFolder()
        let file = try folder.addFile("a/note.txt", "one")
        try folder.addFile("b/note.txt", "two")
        let target = try folder.addFolder("c")

        #expect(throws: FileOperations.Failure.alreadyExists("note.txt")) {
            try FileOperations.move(file, into: folder.url.appending(path: "b"))
        }
        let moved = try FileOperations.move(file, into: target)
        #expect(try String(contentsOf: moved, encoding: .utf8) == "one")
        #expect(!FileManager.default.fileExists(atPath: file.plainPath))
    }

    @Test func refusesToMoveAFolderIntoItself() throws {
        let folder = try TemporaryFolder()
        let outer = try folder.addFolder("outer")
        let inner = try folder.addFolder("outer/inner")
        #expect(!FileOperations.canMove(outer, into: inner))
        #expect(!FileOperations.canMove(inner, into: outer))
        #expect(throws: FileOperations.Failure.intoItself("outer")) { try FileOperations.move(outer, into: inner) }
    }

    @Test func copiesUnderANumberWhenTheNameIsTaken() throws {
        let folder = try TemporaryFolder()
        let file = try folder.addFile("note.txt", "one")
        let copy = try FileOperations.copy(file, into: folder.url)
        #expect(copy.lastPathComponent == "note 2.txt")
    }
}
