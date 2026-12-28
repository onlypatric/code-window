import Foundation
import Testing
@testable import LanguageClient

struct PartsTests {
    @Test(arguments: [
        ("log($1)", "log()", 4), ("for (${1:item} of $2) {$0}", "for (item of ) {}", 5), (#""\$schema": $1"#, #""$schema": "#, 11),
        ("${1|a,b|};", "a;", 0), ("plain", "plain", 5), ("a$0b", "ab", 1), ("${1:a ${2:b}}c", "a bc", 0),
    ])
    func templatesBecomePlainText(template: String, text: String, cursor: Int) {
        #expect(Snippet.plain(template) == (text, cursor))
    }

    @Test func answersComeInManyShapes() throws {
        func decode<T: Decodable>(_ type: T.Type, _ text: String) throws -> T { try JSONDecoder().decode(type, from: Data(text.utf8)) }
        let range = #"{"start":{"line":1,"character":2},"end":{"line":1,"character":3}}"#
        #expect(try decode(Locations.self, "null").all.isEmpty)
        #expect(try decode(Locations.self, #"{"uri":"file:///a%20b.ts","range":\#(range)}"#).all[0].url.path == "/a b.ts")
        #expect(try decode(Locations.self, #"[{"targetUri":"file:///b","targetRange":\#(range),"targetSelectionRange":\#(range)}]"#).all.count == 1)
        #expect(try decode(CompletionList.self, "null").items.isEmpty)
        #expect(try decode(CompletionList.self, #"[{"label":"a"}]"#).items.count == 1)
        #expect(try decode(Markup.self, #"["a",{"language":"ts","value":"b"}]"#).text == "a\n\n```ts\nb\n```")
        let edit = try decode(WorkspaceEdit.self, #"{"documentChanges":[{"textDocument":{"uri":"file:///a"},"edits":[{"range":\#(range),"newText":"x"}]},{"kind":"rename"}]}"#)
        #expect(edit.edits.count == 1 && edit.hasFileOperations)
    }

    @Test func wholeNumbersStayWhole() throws {
        #expect(String(decoding: try JSONEncoder().encode(JSONValue.array([3, .number(1.5), true])), as: UTF8.self) == "[3,1.5,true]")
    }

    private func items(_ labels: [String]) throws -> [CompletionItem] {
        try JSONDecoder().decode([CompletionItem].self, from: JSONSerialization.data(withJSONObject: labels.map { ["label": $0] }))
    }

    @Test(arguments: [
        ("us", ["useState", "user", "User", "focus"], ["useState", "user", "User"]),
        ("uS", ["user", "useState"], ["useState", "user"]),
        ("gUN", ["begun", "getUserName"], ["getUserName"]),
        ("log", ["catalog", "log", "logger"], ["log", "logger", "catalog"]),
        ("", ["b", "a"], ["a", "b"]), ("xyz", ["abc"], []),
    ])
    func completionsAreRanked(typed: String, labels: [String], expected: [String]) throws {
        #expect(CompletionFilter.rank(try items(labels), typed: typed).map(\.label).filter { expected.contains($0) }.first == expected.first)
        #expect(Set(CompletionFilter.rank(try items(labels), typed: typed).map(\.label)).isSuperset(of: expected))
    }

    @Test(arguments: [
        ("Property 'toFixd' does not exist on type 'number'. Did you mean 'toFixed'?", "toFixd", "toFixed"),
        ("Object literal may only specify known properties, but 'nme' does not exist in type 'User'. Did you mean to write 'name'?", "nme", "name"),
        // The marked text isn't the wrong name, so replacing it would break the code.
        ("Property 'toFixd' does not exist on type 'number'. Did you mean 'toFixed'?", "'toFixd'", nil),
        ("Cannot find module './a'. Did you mean './a.js'?", "./a", nil),
        ("Cannot find name 'foo'.", "foo", nil),
    ])
    func spellingComesFromTheMessage(message: String, name: String, expected: String?) throws {
        let place = ["line": 0, "character": 0]
        let data = try JSONSerialization.data(withJSONObject: ["range": ["start": place, "end": place], "message": message])
        #expect(try JSONDecoder().decode(Diagnostic.self, from: data).suggestedSpelling(of: name) == expected)
    }

    @Test func editsApplyTogether() {
        func range(_ line: Int, _ start: Int, _ endLine: Int, _ end: Int) -> PositionRange {
            .init(start: .init(line: line, character: start), end: .init(line: endLine, character: end))
        }
        let edits = [Edit(range: range(0, 0, 0, 0), newText: "A"), Edit(range: range(0, 0, 0, 0), newText: "B"),
                     Edit(range: range(1, 3, 1, 6), newText: "new"), Edit(range: range(9, 0, 9, 0), newText: "end")]
        #expect(Edit.apply(edits, to: "x\r\n👋 old\n") == "ABx\r\n👋 new\nend")
    }
}
