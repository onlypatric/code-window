import Foundation
import Testing
import WebKit
@testable import Workspace

@MainActor
struct MarkdownEditorTests {
    private let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))

    private func open() async throws {
        let page = try #require(MarkdownEditorPage.url)
        view.loadHTMLString(try String(contentsOf: page, encoding: .utf8), baseURL: nil)
        for _ in 0..<200 {
            if try await run("return !!window.editor") as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        Issue.record("The page didn't load")
    }

    private func run(_ script: String, _ values: [String: Any] = [:]) async throws -> Any? {
        try await view.callAsyncJavaScript(script, arguments: values, contentWorld: .page)
    }

    static let sample = """
    ---
    title: x
    ---

    # Title #

    Some *emphasis*, __strong__ and `code` with a [link](a.md "t") and 2 * 3 < 7.
    A second line of it.


    * one
    * two
        * nested

    1) first
    2) second

    - [ ] open
    - [x] done

    > quoted
    > more

    ```swift
    let a = 1

    let b = `2`
    ```

    |a|b|
    |:--|--:|
    |x \\| y|**z**|

    Setext
    ======

    <div align="center">
    <img src="x.png">
    </div>

        indented code

    [ref]: http://example.com

    ***
    The end.

    """

    @Test func whatIsNotTouchedStaysAsWritten() async throws {
        try await open()
        for text in [Self.sample, "", "a", "a\n", "\n\n# b\n\n\n", "- a\n\n- b\n", "text\n- list\n", "```\nunclosed"] {
            let result = try await run("editor.load(text); return editor.markdown()", ["text": text]) as? String
            #expect(result == text)
        }
    }

    @Test func onlyTheEditedBlockIsWrittenAgain() async throws {
        try await open()
        let result = try await run("""
            editor.load(text);
            const heading = document.querySelector("h1");
            heading.textContent = "New title";
            return editor.markdown()
            """, ["text": Self.sample]) as? String
        #expect(result == Self.sample.replacingOccurrences(of: "# Title #", with: "# New title"))
    }

    @Test func writesWhatWasMade() async throws {
        try await open()
        let result = try await run("""
            editor.load("");
            document.getElementById("doc").innerHTML =
                '<h2>Head</h2><p>A <b>bold </b>and <i>it</i> and <code>x*y</code><br></p>'
                + '<table><thead><tr><th>n</th><th style="text-align: right">v</th></tr></thead><tbody><tr><td>a|b</td><td><br></td></tr></tbody></table>'
                + '<ul><li>one<ol><li>two</li></ol></li><li class="task"><input type="checkbox" checked>three</li></ul>'
                + '<pre data-lang="py">print(1)<br></pre><blockquote><p>q</p><p># not a heading</p></blockquote><p>- not a list</p>';
            return editor.markdown()
            """) as? String
        #expect(result == """
        ## Head

        A **bold** and *it* and `x*y`

        | n    | v   |
        | ---- | --: |
        | a\\|b |     |

        - one
          1. two
        - [x] three

        ```py
        print(1)
        ```

        > q
        >
        > \\# not a heading

        \\- not a list

        """)
    }

    @Test func aNewBlockIsTypedInFromItsStart() async throws {
        try await open()
        let result = try await run("""
            editor.load("");
            getSelection().collapse(document.querySelector("#doc p"), 0);
            editor.setBlock("ul");
            document.execCommand("insertText", false, "first");
            return editor.markdown()
            """) as? String
        #expect(result == "- first\n")
    }

    @Test func theBarFormatsWhatIsSelected() async throws {
        try await open()
        for (kind, expected) in [("bold", "a **word** b"), ("italic", "a *word* b"), ("strikeThrough", "a ~~word~~ b"), ("code", "a `word` b"), ("link", "a [word]() b")] {
            let result = try await run("""
                editor.load("a word b\\n");
                getSelection().setBaseAndExtent(document.querySelector("p").firstChild, 2, document.querySelector("p").firstChild, 6);
                editor.format(kind);
                return editor.markdown()
                """, ["kind": kind]) as? String
            #expect(result == expected + "\n")
        }
    }

    @Test func tablesGainAndLoseRowsAndColumns() async throws {
        try await open()
        let result = try await run("""
            editor.load("| a | b |\\n|---|---|\\n| 1 | 2 |\\n");
            getSelection().collapse(document.querySelector("td"), 0);
            editor.tableAction("rowBelow");
            editor.tableAction("columnAfter");
            editor.tableAction("alignCenter");
            const grown = editor.markdown();
            editor.tableAction("deleteColumn");
            getSelection().collapse(document.querySelector("tbody tr:last-child td"), 0);
            editor.tableAction("deleteRow");
            const shrunk = editor.markdown();
            editor.undo();
            editor.undo();
            return [grown, shrunk, editor.markdown()]
            """) as? [String]
        let grown = "| a   |     | b   |\n| --- | :-: | --- |\n| 1   |     | 2   |\n|     |     |     |\n"
        // With the additions gone, it's the table as it was written.
        #expect(result == [grown, "| a | b |\n|---|---|\n| 1 | 2 |\n", grown])
    }

    @Test func turnsBlocksIntoOtherKinds() async throws {
        try await open()
        for (kind, expected) in [("h2", "## word"), ("ul", "- word"), ("ol", "1. word"), ("task", "- [ ] word"), ("quote", "> word"), ("code", "```\nword\n```")] {
            let result = try await run("""
                editor.load("word\\n");
                getSelection().collapse(document.querySelector("p").firstChild, 2);
                editor.setBlock(kind);
                return editor.markdown()
                """, ["kind": kind]) as? String
            #expect(result == expected + "\n")
        }
    }
}
