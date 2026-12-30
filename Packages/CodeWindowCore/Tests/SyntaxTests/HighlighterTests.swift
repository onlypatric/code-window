import Foundation
import Testing
@testable import Syntax

struct HighlighterTests {
    /// The kind of token covering each of the given words.
    private func kinds(of words: [String], in text: String, _ language: SourceLanguage) async throws -> [TokenKind] {
        let highlighter = try #require(await Highlighter(language: language, text: text))
        let tokens = await highlighter.tokens(in: NSRange(location: 0, length: text.utf16.count))
        return words.map { word in
            let location = (text as NSString).range(of: word).location
            return tokens.first { NSLocationInRange(location, $0.range) }?.kind ?? .plain
        }
    }

    @Test(arguments: SourceLanguage.allCases)
    func everyGrammarMatchesItsQueries(language: SourceLanguage) {
        // A Modelfile is read without one.
        #expect((Grammar.configuration(named: language.rawValue) != nil) == (language != .modelfile))
    }

    @Test func typeScriptReact() async throws {
        let text = """
            // note
            const greet = (name: string) => <p className="big">{`Hi ${name}`}</p>
            """
        #expect(try await kinds(of: ["note", "const", "greet", "string", "p ", "className", "\"big", "Hi", "name}"], in: text, .tsx)
            == [.comment, .keyword, .function, .type, .tag, .attribute, .string, .string, .plain])
    }

    @Test func python() async throws {
        let text = "# note\ndef run(x):\n    return \"a\" + 1 if x else None\n"
        #expect(try await kinds(of: ["note", "def", "run", "return", "\"a\"", "1", "None"], in: text, .python)
            == [.comment, .keyword, .function, .keyword, .string, .number, .constant])
    }

    @Test func htmlColorsTheCodeInsideIt() async throws {
        let text = "<style>a { color: red; }</style>\n<script>const x = 1</script>\n<h1>Hi</h1>"
        #expect(try await kinds(of: ["style", "color", "const", "h1", "Hi"], in: text, .html)
            == [.tag, .property, .keyword, .tag, .plain])
    }

    @Test func markdownColorsTheCodeInsideIt() async throws {
        let text = "# Title\n\nSome [link](https://a.b) text\n\n```python\ndef run(): pass\n```\n"
        #expect(try await kinds(of: ["Title", "https", "text", "def"], in: text, .markdown)
            == [.heading, .link, .plain, .keyword])
    }

    @Test func jsonKeysDifferFromValues() async throws {
        #expect(try await kinds(of: ["\"key", "\"value", "true"], in: #"{"key": "value", "b": true}"#, .json)
            == [.property, .string, .constant])
    }

    /// After many small edits the result must equal parsing the text afresh.
    @Test(arguments: SourceLanguage.allCases)
    func editingGivesTheSameResultAsStartingOver(language: SourceLanguage) async throws {
        let samples: [SourceLanguage: String] = [
            .html: "<p>é</p>\n<script>const a = `b`</script>\n<style>p { color: red }</style>\n",
            .markdown: "# A 👋\n\n- *b* `c`\n\n```js\nlet a = 1\n```\n",
            .python: "class A:\n    def b(self):\n        \"\"\"c\"\"\"\n        return f\"{1}\"\n",
            .css: "a:hover { color: #fff; }\n", .json: "{\"a\": [1, true]}\n",
            .shell: "for x in a b; do\n  echo \"$x\" # c\ndone\ncat <<E\nhi\nE\n",
        ]
        let sample = samples[language] ?? "const a = (b) => { return `c${b}` } // d\n"
        let pieces = ["a", "\n", "\"", "{", "}", "/*", "*/", "<", "👋", "    ", "```\n", "</script>", "#"]
        var random = SeededGenerator(state: 42)

        let text = NSMutableString(string: String(repeating: sample, count: 5))
        let highlighter = try #require(await Highlighter(language: language, text: text as String))
        for step in 0..<150 {
            var range = NSRange(location: Int.random(in: 0...text.length, using: &random), length: 0)
            if step % 3 == 0 { range.length = min(Int.random(in: 0...8, using: &random), text.length - range.location) }
            // Editors never split an emoji.
            if range.length > 0 { range = text.rangeOfComposedCharacterSequences(for: range) }
            else if range.location < text.length {
                range.location = text.rangeOfComposedCharacterSequence(at: range.location).location
            }
            let edit = TextEdit(range: range, replacement: step % 3 == 0 ? "" : pieces.randomElement(using: &random)!)
            text.replaceCharacters(in: edit.range, with: edit.replacement)
            await highlighter.apply([edit])
        }

        let all = NSRange(location: 0, length: text.length)
        let fresh = try #require(await Highlighter(language: language, text: text as String))
        #expect(await highlighter.tokens(in: all) == fresh.tokens(in: all))
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state ^ (state >> 29)
    }
}
