import Foundation
import Testing
@testable import Syntax

struct FoldingTests {
    let indents = "class A:\n    def f(self):\n        x\n\n        y\n\n    z\ntop".split(separator: "\n", omittingEmptySubsequences: false).map { Folding.indent(of: $0) }

    @Test func findsBlocksAndWhatsAround() {
        #expect(Folding.end(of: 0, indents: indents) == 6)
        #expect(Folding.end(of: 1, indents: indents) == 4)
        #expect(Folding.end(of: 2, indents: indents) == nil)
        #expect(Folding.enclosing(4, indents: indents) == [0, 1])
        #expect(Folding.enclosing(3, indents: indents) == [0, 1])
        #expect(Folding.enclosing(7, indents: indents) == [])
    }

    @Test func splitsChangesIntoBlocks() {
        let blocks = ChangeBlock.between("a\nb\nc\nd\n", and: "a\nB\nc\nd\ne\n")
        #expect(blocks.map(\.old) == [["b\n"], []])
        #expect(blocks.map(\.new) == [["B\n"], ["e\n"]])
        #expect(blocks[0].touches(1) && !blocks[0].touches(2))
    }
}
