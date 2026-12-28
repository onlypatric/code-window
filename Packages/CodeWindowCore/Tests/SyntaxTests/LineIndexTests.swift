import Foundation
import Testing
@testable import Syntax

struct LineIndexTests {
    @Test func findsLines() {
        let index = LineIndex("ab\n\ncd")
        #expect(index.count == 3)
        #expect([0, 2, 3, 4, 6].map(index.line(at:)) == [0, 0, 1, 2, 2])
    }

    @Test func placesPastTheEndAreCut() {
        let index = LineIndex("ab\ncd")
        #expect(index.location(line: 1, column: 1, length: 5) == 4)
        #expect(index.location(line: 0, column: 9, length: 5) == 2)
        #expect(index.location(line: 7, column: 0, length: 5) == 5)
    }

    @Test func editsMatchStartingOver() {
        let text = NSMutableString(string: "one\ntwo\n\nthree\r\nfour")
        var index = LineIndex(text as String)
        let edits = [
            TextEdit(range: NSRange(location: 3, length: 1), replacement: ""),
            TextEdit(range: NSRange(location: 0, length: 0), replacement: "\n\n"),
            TextEdit(range: NSRange(location: 1, length: 9), replacement: "x\ny"),
            TextEdit(range: NSRange(location: 4, length: 2), replacement: "👋\n"),
        ]
        for edit in edits {
            text.replaceCharacters(in: edit.range, with: edit.replacement)
            index.apply(edit)
            #expect(index == LineIndex(text as String))
        }
    }
}
