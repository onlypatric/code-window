import Testing
@testable import Workspace

struct MarkdownTests {
    @Test func writesBlocksAndInlineStyles() {
        let html = Markdown.html("# Hi\n\nSome **bold** `a<b` [link](b.md).\n\n- one\n- two\n\n```\nx < 1\n```\n\n| a |\n|---|\n| b |\n")
        #expect(html.contains("<h1>Hi</h1>"))
        #expect(html.contains("<strong>bold</strong> <code>a&lt;b</code> <a href=\"b.md\">link</a>"))
        #expect(html.contains("<ul>\n<li>one\n</li>"))
        #expect(html.contains("<pre><code>x &lt; 1\n</code></pre>"))
        #expect(html.contains("<th>a</th>"))
        #expect(html.contains("<td>b</td>"))
    }

    @Test func showsHTMLWithoutRunningIt() {
        #expect(!Markdown.html("<script>alert(1)</script>\n\nHi <img src=x onerror=a()>").contains("<script"))
        #expect(!Markdown.html("[x](javascript:alert(1))").contains("href"))
    }
}
