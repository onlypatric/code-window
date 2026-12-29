import Testing
@testable import Syntax

struct LineChangesTests {
    @Test func tellsAddedModifiedAndRemovedApart() {
        let changes = LineChanges(from: "a\nb\nc\nd\ne\n", to: "a\nB\nc\ne\nf\n")
        #expect(changes.lines == [1: .modified, 4: .added])
        #expect(changes.removedBefore == [3])
        #expect(changes.starts == [1, 3, 4])
    }

    @Test func ignoresLineEndings() {
        #expect(LineChanges(from: "a\r\nb\r\n", to: "a\nb").isEmpty)
    }

    @Test func aNewFileIsAllAdded() {
        #expect(LineChanges(from: "", to: "a\nb\n").lines == [0: .added, 1: .added])
    }
}
