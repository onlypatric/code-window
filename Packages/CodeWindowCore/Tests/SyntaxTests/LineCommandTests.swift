import Foundation
import Testing
@testable import Syntax

struct LineCommandTests {
    private let rules = EditingRules(language: .python, indentUnit: "    ", lineEnding: "\n")

    /// The text after a change, with `|` at the cursor or around the selection.
    private func apply(_ marked: String, _ command: (NSString, NSRange) -> TypingChange?) -> String? {
        let parts = marked.components(separatedBy: "|")
        let text = parts.joined() as NSString
        let selection = NSRange(location: parts[0].utf16.count, length: parts.count > 2 ? parts[1].utf16.count : 0)
        guard let change = command(text, selection) else { return nil }
        let result = NSMutableString(string: text.replacingCharacters(in: change.edit.range, with: change.edit.replacement))
        if change.selection.length > 0 { result.insert("|", at: NSMaxRange(change.selection)) }
        result.insert("|", at: change.selection.location)
        return result as String
    }

    private func move(_ text: String, down: Bool) -> String? {
        apply(text) { rules.moveLines(in: $0, selection: $1, down: down) }
    }

    @Test func movesOneLine() {
        #expect(move("a\nb|b\nc\n", down: false) == "b|b\na\nc\n")
        #expect(move("a\nb|b\nc\n", down: true) == "a\nc\nb|b\n")
    }

    @Test func movesPastTheLastLineWithoutAnEnding() {
        #expect(move("|a\nb", down: true) == "b\n|a")
        #expect(move("a\n|b", down: false) == "|b\na")
    }

    @Test func staysAtTheEnds() {
        #expect(move("|a\nb", down: false) == nil)
        #expect(move("a\n|b", down: true) == nil)
        #expect(move("a\n|b\n", down: true) == nil)
    }

    @Test func movesASelectionOfLines() {
        #expect(move("x\n|a\nb|\ny\n", down: true) == "x\ny\n|a\nb|\n")
        // Ending at the start of a line leaves that line where it is.
        #expect(move("x\n|a\n|y\n", down: false) == "|a\n|x\ny\n")
    }

    @Test func keepsWindowsLineEndings() {
        let windows = EditingRules(language: nil, indentUnit: "    ", lineEnding: "\r\n")
        #expect(apply("a\r\n|b") { windows.moveLines(in: $0, selection: $1, down: false) } == "|b\r\na")
    }

    @Test func duplicates() {
        #expect(apply("a|b\nc") { rules.duplicateLines(in: $0, selection: $1, down: true) } == "ab\na|b\nc")
        #expect(apply("a|b") { rules.duplicateLines(in: $0, selection: $1, down: false) } == "a|b\nab")
    }

    @Test func deletes() {
        func delete(_ text: String) -> String? { apply(text) { rules.deleteLines(in: $0, selection: $1) } }
        #expect(delete("a\nbb|b\ncccc\n") == "a\ncc|cc\n")
        #expect(delete("aaa\nbb|") == "aa|a")
        #expect(delete("|a") == "|")
    }

    @Test func insertsLines() {
        func insert(_ text: String, above: Bool) -> String? { apply(text) { rules.insertLine(in: $0, selection: $1, above: above) } }
        #expect(insert("    a|b\nc", above: false) == "    ab\n    |\nc")
        #expect(insert("    a|b\nc", above: true) == "    |\n    ab\nc")
        #expect(insert("if x:| pass", above: false) == "if x: pass\n|")
        #expect(insert("f(|)", above: false) == "f()\n|")
    }

    @Test func joins() {
        #expect(apply("a|a\n    bb\nc") { rules.joinLines(in: $0, selection: $1) } == "aa| bb\nc")
        #expect(apply("a|") { rules.joinLines(in: $0, selection: $1) } == nil)
    }

    @Test(arguments: [
        ("<div", "<div>|</div>"), (#"<a href="x>y""#, #"<a href="x>y">|</a>"#), ("return <Foo.Bar on={go}", "return <Foo.Bar on={go}>|</Foo.Bar>"),
        ("<br", nil), ("<img src='a' /", nil), ("Array<string", nil), ("if (a < b", nil), ("const f = () =", nil), ("</div", nil),
    ])
    func closesTags(before: String, after: String?) {
        let tsx = EditingRules(language: .tsx, indentUnit: "  ", lineEnding: "\n")
        #expect(apply(before + "|") { tsx.typing(">", in: $0, selection: $1) } == after)
    }

    @Test func homeGoesToTheTextAndThenTheStart() {
        let text = "a\n    b" as NSString
        #expect(rules.home(in: text, from: 7) == 6)
        #expect(rules.home(in: text, from: 6) == 2)
        #expect(rules.home(in: text, from: 2) == 6)
    }
}
