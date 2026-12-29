import Foundation

/// Markdown as a page to read, using the system's own parser.
public enum Markdown {
    public static func page(_ markdown: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8"><style>
        :root { color-scheme: light dark }
        body { font: 15px/1.6 -apple-system, sans-serif; max-width: 760px; margin: 0 auto; padding: 24px }
        pre, code { font-family: ui-monospace, monospace; font-size: .9em; background: rgb(128 128 128 / .14); border-radius: 5px }
        code { padding: 1px 4px } pre { padding: 12px; overflow-x: auto } pre code { background: none; padding: 0 }
        img { max-width: 100% } a { color: LinkText }
        blockquote { margin-left: 0; padding-left: 14px; border-left: 3px solid rgb(128 128 128 / .4); opacity: .8 }
        table { border-collapse: collapse } td, th { border: 1px solid rgb(128 128 128 / .35); padding: 4px 10px }
        h1, h2 { border-bottom: 1px solid rgb(128 128 128 / .3); padding-bottom: 4px }
        </style></head><body>
        \(html(markdown))
        </body></html>
        """
    }

    /// The body alone. HTML written in the file is shown, not run.
    public static func html(_ markdown: String) -> String {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: markdown, options: options) else { return "<pre>\(escape(markdown))</pre>" }
        var output = ""
        var open: [(id: Int, close: String)] = []
        var isHeaderRow = false
        for run in parsed.runs {
            // Outermost first.
            let blocks = Array((run.presentationIntent?.components ?? []).reversed())
            var same = 0
            while same < min(open.count, blocks.count), open[same].id == blocks[same].identity { same += 1 }
            while open.count > same { output += open.removeLast().close }
            for block in blocks.dropFirst(same) {
                let (start, close): (String, String)
                switch block.kind {
                case .paragraph:
                    // A list's items stay close together.
                    let inList = blocks.contains { if case .listItem = $0.kind { true } else { false } }
                    (start, close) = inList ? ("", "\n") : ("<p>", "</p>\n")
                case .header(let level): (start, close) = ("<h\(level)>", "</h\(level)>\n")
                case .orderedList: (start, close) = ("<ol>\n", "</ol>\n")
                case .unorderedList: (start, close) = ("<ul>\n", "</ul>\n")
                case .listItem: (start, close) = ("<li>", "</li>\n")
                case .codeBlock: (start, close) = ("<pre><code>", "</code></pre>\n")
                case .blockQuote: (start, close) = ("<blockquote>\n", "</blockquote>\n")
                case .table: (start, close) = ("<table>\n", "</table>\n")
                case .tableHeaderRow: (start, close, isHeaderRow) = ("<tr>", "</tr>\n", true)
                case .tableRow: (start, close, isHeaderRow) = ("<tr>", "</tr>\n", false)
                case .tableCell: (start, close) = isHeaderRow ? ("<th>", "</th>") : ("<td>", "</td>")
                case .thematicBreak: (start, close) = ("<hr>\n", "")
                @unknown default: (start, close) = ("<div>", "</div>\n")
                }
                output += start
                open.append((block.identity, close))
            }
            if blocks.last.map({ $0.kind == .thematicBreak }) == true { continue }

            var text = escape(String(parsed[run.range].characters))
            let inline = run.inlinePresentationIntent ?? []
            if inline.contains(.softBreak) { text = "\n" }
            if inline.contains(.lineBreak) { text = "<br>\n" }
            if let image = run.imageURL { text = "<img src=\"\(escape(image.relativeString))\" alt=\"\(text)\">" }
            if inline.contains(.code) { text = "<code>\(text)</code>" }
            if inline.contains(.emphasized) { text = "<em>\(text)</em>" }
            if inline.contains(.stronglyEmphasized) { text = "<strong>\(text)</strong>" }
            if inline.contains(.strikethrough) { text = "<s>\(text)</s>" }
            if let link = run.link, !["javascript", "data"].contains(link.scheme?.lowercased()) {
                text = "<a href=\"\(escape(link.relativeString))\">\(text)</a>"
            }
            output += text
        }
        while !open.isEmpty { output += open.removeLast().close }
        return output
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
