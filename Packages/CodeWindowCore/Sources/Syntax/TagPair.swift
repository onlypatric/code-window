import Foundation

/// The two names of an element, `<div>` and `</div>`, so renaming one renames
/// the other. Works in HTML and in JSX.
public enum TagPair {
    public struct Match: Equatable, Sendable {
        /// The name being edited, and the other one.
        public var name: NSRange
        public var partner: NSRange

        public init(name: NSRange, partner: NSRange) {
            self.name = name
            self.partner = partner
        }
    }

    private struct Tag {
        var name: String
        var range: NSRange
        var isClosing: Bool
    }

    /// The pair whose name is at a position, counted in UTF-16 units. Both ends
    /// of the name count. Nil outside a tag name, or without a partner.
    public static func match(in text: String, at location: Int) -> Match? {
        let tags = scan(Array(text.utf16))
        guard let index = tags.firstIndex(where: { location >= $0.range.location && location <= NSMaxRange($0.range) })
        else { return nil }
        let tag = tags[index]
        var depth = 0
        // Forwards from an opening tag, backwards from a closing one.
        let rest = tag.isClosing ? Array(tags[..<index].reversed()) : Array(tags[(index + 1)...])
        for other in rest where other.name == tag.name {
            if other.isClosing == tag.isClosing {
                depth += 1
            } else if depth == 0 {
                return Match(name: tag.range, partner: other.range)
            } else {
                depth -= 1
            }
        }
        return nil
    }

    /// Whether what's typed can be part of a tag's name.
    public static func isName(_ text: String) -> Bool {
        text.allSatisfy { $0.isLetter || $0.isNumber || "-_.:".contains($0) }
    }

    private static func scan(_ text: [UInt16]) -> [Tag] {
        func character(_ index: Int) -> Character {
            index < text.count ? Character(UnicodeScalar(text[index]) ?? " ") : "\0"
        }
        var tags: [Tag] = [], i = 0
        while i < text.count {
            guard character(i) == "<" else { i += 1; continue }
            // A comment.
            if character(i + 1) == "!", character(i + 2) == "-", character(i + 3) == "-" {
                i += 4
                while i < text.count, !(character(i) == "-" && character(i + 1) == "-" && character(i + 2) == ">") { i += 1 }
                continue
            }
            let isClosing = character(i + 1) == "/"
            var j = i + (isClosing ? 2 : 1)
            let start = j
            while j < text.count, isName(String(character(j))) { j += 1 }
            let name = String(decoding: text[start..<j], as: UTF16.self)
            // A comparison, or a type such as `Array<string>`, isn't a tag.
            let isAfterWord = !isClosing && i > 0 && (character(i - 1).isLetter || character(i - 1).isNumber)
            let next = character(j)
            guard !isAfterWord, next.isWhitespace || next == ">" || next == "/" || next == "\0",
                  name.first.map({ $0.isLetter }) ?? (next == ">") else { i += 1; continue }
            let range = NSRange(location: start, length: j - start)
            // To the end of the tag, over values in quotes and braces.
            var quote: Character?, braces = 0, isSelfClosing = false
            while j < text.count {
                let c = character(j)
                if let open = quote {
                    if c == open { quote = nil }
                } else if c == "\"" || c == "'" || c == "`" {
                    quote = c
                } else if c == "{" {
                    braces += 1
                } else if c == "}" {
                    braces -= 1
                } else if braces <= 0, c == ">" {
                    isSelfClosing = !isClosing && character(j - 1) == "/"
                    break
                } else if braces <= 0, c == "<" {
                    break
                }
                j += 1
            }
            if !isSelfClosing { tags.append(Tag(name: name, range: range, isClosing: isClosing)) }
            // Elements can be written inside braces, so only the name is skipped.
            i = NSMaxRange(range)
        }
        return tags
    }
}

/// Turns abbreviations such as `ul.menu>li*3` into markup.
public enum Emmet {
    public struct Expansion: Equatable, Sendable {
        public var text: String
        /// Where typing goes on, in UTF-16 units.
        public var cursor: Int
    }

    private struct Node {
        var tag = "", id = ""
        var classes: [String] = [], attributes: [String] = []
        var text = ""
        var count = 1
        var children: [Node] = []
    }

    private static let tags: Set<String> = [
        "a", "abbr", "article", "aside", "audio", "b", "blockquote", "body", "br", "button", "canvas", "caption", "code", "col",
        "dd", "details", "dialog", "div", "dl", "dt", "em", "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2", "h3",
        "h4", "h5", "h6", "head", "header", "hr", "i", "iframe", "img", "input", "label", "legend", "li", "link", "main", "meta",
        "nav", "ol", "option", "p", "pre", "script", "section", "select", "small", "source", "span", "strong", "style", "summary",
        "sup", "svg", "table", "tbody", "td", "textarea", "tfoot", "th", "thead", "tr", "ul", "video",
    ]
    private static let empty: Set<String> = ["br", "col", "hr", "img", "input", "link", "meta", "source"]

    /// The abbreviation at the end of a line's text before the cursor. Only
    /// what can't be ordinary code counts: it must be all there is on the line.
    public static func abbreviation(endingLine line: String) -> String? {
        let text = line.drop { $0 == " " || $0 == "\t" }
        guard let first = text.first, first == "." || first == "#" || first.isLetter else { return nil }
        let plain = !text.contains { ".#>*+[{".contains($0) }
        let start = text.prefix { $0.isLetter || $0.isNumber }
        if plain { return tags.contains(String(text)) ? String(text) : nil }
        // Spaces are only allowed inside brackets and braces.
        var depth = 0
        for character in text {
            if "[{".contains(character) { depth += 1 }
            if "]}".contains(character) { depth -= 1 }
            if depth == 0, !(character.isLetter || character.isNumber || "-_.#>*+]}$".contains(character)) { return nil }
        }
        guard depth == 0, first == "." || first == "#" || tags.contains(String(start)) || start.first?.isUppercase == true else { return nil }
        return String(text)
    }

    public static func expand(_ abbreviation: String, jsx: Bool, indent: String, unit: String) -> Expansion? {
        var rest = Substring(abbreviation)
        guard let nodes = parse(&rest), rest.isEmpty, !nodes.isEmpty else { return nil }
        var cursor: Int?
        var output = ""
        func write(_ node: Node, number: Int, depth: Int) {
            func numbered(_ text: String) -> String { text.replacingOccurrences(of: "$", with: String(number)) }
            let pad = depth == 0 && output.isEmpty ? "" : "\n" + indent + String(repeating: unit, count: depth)
            var open = node.tag
            if !node.id.isEmpty { open += " id=\"\(numbered(node.id))\"" }
            if !node.classes.isEmpty { open += " \(jsx ? "className" : "class")=\"\(numbered(node.classes.joined(separator: " ")))\"" }
            for attribute in node.attributes { open += " " + numbered(attribute) }
            if node.tag == "a", !node.attributes.contains(where: { $0.hasPrefix("href") }) { open += " href=\"\"" }
            if node.tag == "img", !node.attributes.contains(where: { $0.hasPrefix("src") }) { open += " src=\"\" alt=\"\"" }
            if empty.contains(node.tag) {
                output += pad + "<\(open)\(jsx ? " /" : "")>"
                return
            }
            output += pad + "<\(open)>"
            if node.children.isEmpty {
                if node.text.isEmpty { if cursor == nil { cursor = output.utf16.count } } else { output += numbered(node.text) }
            } else {
                output += numbered(node.text)
                for child in node.children {
                    for index in 1...child.count { write(child, number: index, depth: depth + 1) }
                }
                output += "\n" + indent + String(repeating: unit, count: depth)
            }
            output += "</\(node.tag)>"
        }
        for node in nodes {
            for index in 1...node.count { write(node, number: index, depth: 0) }
        }
        return Expansion(text: output, cursor: cursor ?? output.utf16.count)
    }

    /// Siblings separated by `+`, each with its children after `>`.
    private static func parse(_ rest: inout Substring) -> [Node]? {
        var nodes: [Node] = []
        repeat {
            func name() -> String {
                let found = rest.prefix { $0.isLetter || $0.isNumber || "-_$".contains($0) }
                rest.removeFirst(found.count)
                return String(found)
            }
            var node = Node()
            node.tag = name()
            var hasMore = true
            while hasMore, let next = rest.first {
                switch next {
                case ".": rest.removeFirst(); node.classes.append(name())
                case "#": rest.removeFirst(); node.id = name()
                case "[", "{":
                    let close: Character = next == "[" ? "]" : "}"
                    guard let end = rest.firstIndex(of: close) else { return nil }
                    let inside = String(rest[rest.index(after: rest.startIndex)..<end])
                    if next == "[" { node.attributes += inside.split(separator: " ").map { $0.contains("=") ? String($0) : "\($0)=\"\"" } }
                    else { node.text = inside }
                    rest = rest[rest.index(after: end)...]
                case "*":
                    rest.removeFirst()
                    let digits = rest.prefix(while: { $0.isNumber })
                    guard let count = Int(digits), (1...50).contains(count) else { return nil }
                    node.count = count
                    rest.removeFirst(digits.count)
                default: hasMore = false
                }
            }
            if node.tag.isEmpty {
                guard !node.classes.isEmpty || !node.id.isEmpty else { return nil }
                node.tag = "div"
            }
            if rest.first == ">" {
                rest.removeFirst()
                guard let children = parse(&rest) else { return nil }
                node.children = children
            }
            nodes.append(node)
            guard rest.first == "+" else { break }
            rest.removeFirst()
        } while true
        return nodes
    }
}
