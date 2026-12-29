import Foundation
import Testing
@testable import Syntax

struct FoldingTests {
    let indents = "class A:\n    def f(self):\n        x\n\n        y\n\n    z\ntop".split(separator: "\n", omittingEmptySubsequences: false).map { Folding.indent(of: $0) }

    private func end(_ line: Int) -> Int? { Folding.end(of: line, count: indents.count) { indents[$0] } }
    private func around(_ line: Int) -> [Int] { Folding.enclosing(line, count: indents.count) { indents[$0] } }

    @Test func findsBlocksAndWhatsAround() {
        #expect(end(0) == 6)
        #expect(end(1) == 4)
        #expect(end(2) == nil)
        #expect(around(4) == [0, 1])
        #expect(around(3) == [0, 1])
        #expect(around(7) == [])
    }

    @Test func splitsChangesIntoBlocks() {
        let blocks = ChangeBlock.between("a\nb\nc\nd\n", and: "a\nB\nc\nd\ne\n")
        #expect(blocks.map(\.old) == [["b\n"], []])
        #expect(blocks.map(\.new) == [["B\n"], ["e\n"]])
        #expect(blocks[0].touches(1) && !blocks[0].touches(2))
    }
}
