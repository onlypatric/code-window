import Foundation
import Testing
@testable import Syntax

struct MultiCursorTests {
    private func cursor(_ location: Int, _ length: Int = 0) -> NSRange { NSRange(location: location, length: length) }

    @Test func typingAtEveryCursorMovesTheLaterOnes() {
        let result = MultiCursor.combine([
            MultiCursor.replacing(cursor(4, 1), with: "xy"), MultiCursor.replacing(cursor(0, 1), with: "xy"),
        ])
        #expect(result.edits.map(\.range) == [cursor(0, 1), cursor(4, 1)])
        #expect(result.selections == [cursor(2), cursor(7)])
    }

    @Test func overlappingDeletionsBecomeOneCursor() {
        let text = "abc" as NSString
        let result = MultiCursor.combine([
            MultiCursor.deleting(cursor(1, 1), in: text, forward: false),
            MultiCursor.deleting(cursor(2), in: text, forward: false),
        ])
        #expect(result.edits.count == 1 && result.selections == [cursor(1)])
    }

    @Test func deletesWholeCharacters() {
        let change = MultiCursor.deleting(cursor(3), in: "a👋" as NSString, forward: false)
        #expect(change.edit.range == cursor(1, 2))
    }

    @Test func moves() {
        let text = "one two\nab\nthree" as NSString
        func move(_ from: NSRange, _ movement: MultiCursor.Movement, selecting: Bool = false) -> NSRange {
            MultiCursor.moving(from, movement, in: text, selecting: selecting)
        }
        #expect(move(cursor(0), .wordRight) == cursor(3))
        #expect(move(cursor(7), .wordLeft) == cursor(4))
        #expect(move(cursor(6), .down) == cursor(10))
        #expect(move(cursor(13), .up) == cursor(10))
        #expect(move(cursor(2), .lineEnd) == cursor(7))
        #expect(move(cursor(4, 3), .left) == cursor(4))
        #expect(move(cursor(4), .right, selecting: true) == cursor(4, 1))
        #expect(move(cursor(14), .down) == cursor(16))
    }

    @Test func findsTheNextWholeWordAndWraps() {
        let text = "item items item" as NSString
        #expect(MultiCursor.next(in: text, after: cursor(11, 4), selected: [cursor(11, 4)], wholeWords: true) == cursor(0, 4))
        #expect(MultiCursor.next(in: text, after: cursor(0, 4), selected: [cursor(0, 4)], wholeWords: false) == cursor(5, 4))
        let both = [cursor(0, 4), cursor(11, 4)]
        #expect(MultiCursor.next(in: text, after: cursor(0, 4), selected: both, wholeWords: true) == nil)
    }

    @Test func wordsAroundAPosition() {
        let text = "a_b = $c" as NSString
        #expect(MultiCursor.word(in: text, at: 3) == cursor(0, 3))
        #expect(MultiCursor.word(in: text, at: 6) == cursor(6, 2))
        #expect(MultiCursor.word(in: text, at: 4) == nil)
    }

    @Test func matchesBrackets() {
        let text = "f(a[0], (b))" as NSString
        #expect(MultiCursor.matchingBrackets(in: text, at: 1)! == (1, 11))
        #expect(MultiCursor.matchingBrackets(in: text, at: 12)! == (11, 1))
        #expect(MultiCursor.matchingBrackets(in: text, at: 3)! == (3, 5))
        #expect(MultiCursor.matchingBrackets(in: "(" as NSString, at: 0) == nil)
    }
}
