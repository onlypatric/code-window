import Foundation

/// Works out what "Preview This" means at a place in a React file.
public enum ReactSource {
    public struct Component: Equatable, Sendable {
        /// The name it's declared with, or nil for an unnamed default export.
        public var name: String?
        /// What it's imported as: `default`, its name, or nil if it isn't
        /// exported.
        public var export: String?

        public init(name: String?, export: String?) {
            self.name = name
            self.export = export
        }

        public var isDefault: Bool { export == "default" }
    }

    /// An element in JSX, such as `<Button tone="danger">`.
    public struct Usage: Equatable, Sendable {
        public var name: String
        /// Where the name starts, in UTF-16 units.
        public var location: Int
        /// The attributes written out as values, as JSON.
        public var props: [String: String]
    }

    public enum Target: Equatable, Sendable {
        case component(Component)
        case usage(Usage)
    }

    /// What a right click at a position, in UTF-16 units, is about.
    public static func target(at location: Int, in text: String) -> Target? {
        if let usage = usage(at: location, in: text) { return .usage(usage) }
        return component(at: location, in: text).map { .component($0) }
    }

    // MARK: Declarations

    /// Every component declared at the top level, with where each starts.
    public static func components(in text: String) -> [(location: Int, component: Component)] {
        let string = text as NSString
        func matches(_ pattern: String) -> [NSTextCheckingResult] {
            guard let expression = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines) else { return [] }
            return expression.matches(in: text, range: NSRange(location: 0, length: string.length))
        }
        func group(_ match: NSTextCheckingResult, _ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : string.substring(with: range)
        }

        // Exports written apart from the declaration.
        var exports: [String: String] = [:]
        for match in matches(#"^export\s+default\s+(?:(?:React\.)?(?:memo|forwardRef)\(\s*)?([A-Z]\w*)\b"#) {
            if let name = group(match, 1) { exports[name] = "default" }
        }
        for match in matches(#"^export\s*\{([^}]*)\}(?!\s*from)"#) {
            for part in (group(match, 1) ?? "").split(separator: ",") {
                let words = part.split(whereSeparator: \.isWhitespace).map(String.init)
                if let name = words.first { exports[name] = words.count == 3 && words[1] == "as" ? words[2] : name }
            }
        }

        var found: [(Int, Component)] = []
        for match in matches(#"^(export\s+)?(default\s+)?(?:async\s+)?(?:function\*?|class|const|let|var)\s+([A-Z]\w*)"#) {
            guard let name = group(match, 3) else { continue }
            // Constants in capitals aren't components.
            guard name.count == 1 || name.contains(where: \.isLowercase) else { continue }
            let export = group(match, 2) != nil ? "default" : group(match, 1) != nil ? name : exports[name]
            found.append((match.range.location, Component(name: name, export: export)))
        }
        for match in matches(#"^export\s+default\s+(?:async\s+)?(?:function\s*\(|\(|(?:React\.)?(?:memo|forwardRef)\(\s*(?:async\s*)?(?:function|\())"#) {
            found.append((match.range.location, Component(name: nil, export: "default")))
        }
        return found.sorted { $0.0 < $1.0 }.map { (location: $0.0, component: $0.1) }
    }

    /// The component around a position, or else the file's main one.
    public static func component(at location: Int, in text: String) -> Component? {
        let all = components(in: text)
        let string = text as NSString
        let line = NSMaxRange(string.lineRange(for: NSRange(location: min(max(location, 0), string.length), length: 0)))
        return all.last { $0.location < line }?.component
            ?? all.first { $0.component.isDefault }?.component ?? all.first?.component
    }

    // MARK: Usages

    private static func usage(at location: Int, in text: String) -> Usage? {
        let string = text as NSString
        guard location >= 0, location <= string.length else { return nil }
        func isName(_ index: Int) -> Bool {
            guard index >= 0, index < string.length, let scalar = UnicodeScalar(string.character(at: index)) else { return false }
            return Character(scalar).isLetter || Character(scalar).isNumber || scalar == "_"
        }
        var start = location
        while isName(start - 1) { start -= 1 }
        var end = location
        while isName(end) { end += 1 }
        guard end > start, start > 0, string.character(at: start - 1) == 60 /* < */, !isName(start - 2) else { return nil }
        let name = string.substring(with: NSRange(location: start, length: end - start))
        guard name.first?.isUppercase == true else { return nil }
        return Usage(name: name, location: start, props: attributes(Array(text.utf16), from: end))
    }

    /// The attributes whose values can be read without running anything.
    private static func attributes(_ text: [UInt16], from start: Int) -> [String: String] {
        var i = start, props: [String: String] = [:]
        func character(_ index: Int) -> Character {
            index < text.count ? Character(UnicodeScalar(text[index]) ?? " ") : "\0"
        }
        while i < text.count {
            while character(i).isWhitespace { i += 1 }
            let nameStart = i
            while character(i).isLetter || character(i).isNumber || "-_".contains(character(i)) { i += 1 }
            if i == nameStart {
                // `{...rest}` is skipped; anything else ends the tag.
                guard character(i) == "{" else { break }
                i = closing(text, from: i) + 1
                continue
            }
            let name = String(decoding: text[nameStart..<i], as: UTF16.self)
            guard character(i) == "=" else { props[name] = "true"; continue }
            i += 1
            if character(i) == "\"" || character(i) == "'" {
                let quote = character(i), from = i + 1
                i = from
                while i < text.count, character(i) != quote { i += 1 }
                props[name] = ComponentPreview.json(String(decoding: text[from..<min(i, text.count)], as: UTF16.self))
                i += 1
            } else if character(i) == "{" {
                let end = closing(text, from: i)
                let inside = String(decoding: text[(i + 1)..<max(i + 1, min(end, text.count))], as: UTF16.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if ComponentPreview.isValid(inside) {
                    props[name] = inside
                } else if inside.count > 1, inside.first == "'" || inside.first == "`", inside.last == inside.first, !inside.contains("${") {
                    props[name] = ComponentPreview.json(String(inside.dropFirst().dropLast()))
                }
                i = end + 1
            } else {
                break
            }
        }
        return props
    }

    /// The brace that closes the one at a position, skipping text in quotes.
    private static func closing(_ text: [UInt16], from start: Int) -> Int {
        var depth = 0, quote: UInt16?, i = start
        while i < text.count {
            let c = text[i]
            if let open = quote {
                if c == open { quote = nil }
            } else if c == 34 || c == 39 || c == 96 {
                quote = c
            } else if c == 123 {
                depth += 1
            } else if c == 125 {
                depth -= 1
                if depth == 0 { return i }
            }
            i += 1
        }
        return text.count
    }

    // MARK: Pages

    /// Whether a component is most likely a whole page rather than a part.
    public static func isPage(_ component: Component, at path: String) -> Bool {
        let parts = path.split(separator: "/").map(String.init)
        let file = (parts.last ?? "") as NSString
        let stem = file.deletingPathExtension
        // Other components written in a page's file are still parts.
        if parts.dropLast().contains("app"), ["page", "layout", "not-found", "error", "loading"].contains(stem) { return component.isDefault }
        if parts.dropLast().contains("pages"), !parts.contains("api"), !stem.hasPrefix("_") { return component.isDefault }
        guard component.isDefault, !parts.contains("components") else { return false }
        return true
    }
}
