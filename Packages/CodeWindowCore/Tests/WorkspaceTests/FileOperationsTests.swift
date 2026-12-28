import Foundation
import Testing
import Workspace

struct FileOperationsTests {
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
}
