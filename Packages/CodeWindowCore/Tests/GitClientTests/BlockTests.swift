import Foundation
import Syntax
import Testing
@testable import GitClient

struct BlockTests {
    @Test(arguments: ["a\nb\nc\nd\ne\nf\ng\nh\n", "x\na\nb\nc\nd\ne\nf\ng\nh", "a\nB\nc\nd\ne\nf\ng\nH\n", "a\nc\nd\ne\nf\ng\nh\n", ""])
    func oneBlockCanBeStaged(edited: String) async throws {
        let repo = try await TestRepository()
        let original = "a\nb\nc\nd\ne\nf\ng\nh\n"
        try repo.write("f.txt", original)
        try await repo.commitAll("one")
        try repo.write("f.txt", edited)
        let blocks = ChangeBlock.between(original, and: edited)
        guard let block = blocks.last else { return }
        try await repo.repository.stage(patch: block.patch(path: "f.txt", old: original))
        // What's staged is the old text with just that block in it.
        var expected = original.split(separator: "\n", omittingEmptySubsequences: false).dropLast().map { $0 + "\n" }
        expected.replaceSubrange(block.oldStart..<block.oldStart + block.old.count, with: block.new.map { Substring($0) + "" })
        let staged = try await repo.repository.git.run("show", ":f.txt").text
        #expect(staged == expected.joined())
    }

    @Test func blameNamesWhoWroteALine() async throws {
        let repo = try await TestRepository()
        try repo.write("f.txt", "one\n")
        try await repo.commitAll("first words")
        let found = try await repo.repository.blame(path: "f.txt", line: 0, contents: "one\ntwo\n")
        #expect(found?.author == "Ada")
        #expect(found?.summary == "first words")
        #expect(try await repo.repository.blame(path: "f.txt", line: 1, contents: "one\ntwo\n") == nil)
    }
}
