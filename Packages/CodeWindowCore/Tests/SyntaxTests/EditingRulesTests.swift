import Foundation
import Testing
import Syntax

/// In these texts `|` marks the cursor, or both ends of the selection.
struct EditingRulesTests {
    private func rules(_ language: SourceLanguage?, indent: String = "  ", lineEnding: String = "\n") -> EditingRules {
        EditingRules(language: language, indentUnit: indent, lineEnding: lineEnding)
    }

    private func apply(_ marked: String, _ command: (NSString, NSRange) -> TypingChange?) -> String? {
        let parts = marked.components(separatedBy: "|")
        let text = NSMutableString(string: parts.joined())
        let start = parts[0].utf16.count
        guard let change = command(text, NSRange(location: start, length: parts.count == 3 ? parts[1].utf16.count : 0))
        else { return nil }
        text.replaceCharacters(in: change.edit.range, with: change.edit.replacement)
        if change.selection.length > 0 { text.insert("|", at: NSMaxRange(change.selection)) }
        text.insert("|", at: change.selection.location)
        return text as String
    }

    @Test(arguments: [
        ("  a|", "  a\n  |"),
        ("if (x) {|}", "if (x) {\n  |\n}"),
        ("  f(|", "  f(\n    |"),
        ("a|b", "a\n|b"),
    ])
    func newline(before: String, after: String) {
        #expect(apply(before, rules(.typescript).newline) == after)
    }

    @Test func newlineAfterPythonColon() {
        #expect(apply("def a():|", rules(.python, indent: "    ").newline) == "def a():\n    |")
        #expect(apply("# note:|", rules(.python, indent: "    ").newline) == "# note:\n|")
    }

    @Test func newlineKeepsTheFilesLineEnding() {
        #expect(apply("a|", rules(.css, lineEnding: "\r\n").newline) == "a\r\n|")
    }

    @Test(arguments: [
        ("f|", "(", "f(|)"), ("f(|)", ")", "f()|"), ("|a|", "[", "[|a|]"), ("x = |", "\"", "x = \"|\""),
    ])
    func pairs(before: String, typed: String, after: String) {
        #expect(apply(before) { rules(.typescript).typing(typed, in: $0, selection: $1) } == after)
    }

    @Test(arguments: [("|a", "("), ("don|", "'"), ("a|", "b")])
    func leavesOtherTypingAlone(before: String, typed: String) {
        #expect(apply(before) { rules(.typescript).typing(typed, in: $0, selection: $1) } == nil)
    }

    @Test func deletesEmptyPairs() {
        #expect(apply("f(|)", rules(.typescript).deleteBackward) == "f|")
        #expect(apply("f(a|)", rules(.typescript).deleteBackward) == nil)
    }

    @Test(arguments: [("a|", "a |"), ("|a|", "  |"), ("|a\n\nb|", "|  a\n\n  b|")])
    func indent(before: String, after: String) {
        #expect(apply(before, rules(.typescript).indent) == after)
    }

    @Test func outdent() {
        #expect(apply("    a|", rules(.typescript).outdent) == "  a|")
        #expect(apply("|  a\n\tb\n|c", rules(.typescript).outdent) == "|a\nb|\nc")
    }

    @Test(arguments: [SourceLanguage.typescript, .python, .css, .html])
    func commentingTwiceRestoresTheText(language: SourceLanguage) throws {
        let text = "|  a\n\n    b|\n"
        let commented = try #require(apply(text, rules(language).toggleComment))
        #expect(commented != text)
        #expect(apply(commented, rules(language).toggleComment) == text)
    }

    @Test func commentMarkersLineUp() {
        #expect(apply("|  a\n    b|", rules(.python).toggleComment) == "|  # a\n  #   b|")
        #expect(apply("a|", rules(.css).toggleComment) == "/* a */|")
    }

    @Test func detectsIndentation() {
        #expect(EditingRules(language: .python, text: "a:\n  b:\n    c\n").indentUnit == "  ")
        #expect(EditingRules(language: .python, text: "a:\n\tb\n").indentUnit == "\t")
        #expect(EditingRules(language: .python, text: "").indentUnit == "    ")
        #expect(EditingRules(language: .css, text: "").indentUnit == "  ")
        #expect(EditingRules(language: .css, text: "a\r\nb").lineEnding == "\r\n")
    }
}
