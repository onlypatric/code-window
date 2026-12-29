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
