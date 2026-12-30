import Foundation

/// Reads an Ollama Modelfile: the colors, the mistakes, and what can be typed
/// next. It has no grammar; the format is a few instructions with three ways of
/// writing a value, and Go templates inside one of them.
public enum Modelfile {
    public struct Problem: Equatable, Sendable {
        public var range: NSRange
        public var isError: Bool
        public var message: String
    }

    public struct Scan: Sendable {
        /// In order, without overlaps.
        public var tokens: [Token] = []
        public var problems: [Problem] = []
        /// What `FROM` names.
        public var base: String?
        /// Files named by `FROM` or `ADAPTER` as paths, to check they're there.
        public var paths: [(path: String, range: NSRange)] = []
    }

    public static let instructions = [
        "FROM", "PARAMETER", "SYSTEM", "TEMPLATE", "MESSAGE", "ADAPTER", "LICENSE",
        "REQUIRES", "RENDERER", "PARSER", "CAPABILITY", "DRAFT",
    ]

    enum Kind { case integer, decimal, boolean, text }

    public struct Parameter: Sendable {
        public let name: String
        let kind: Kind
        /// What it does and what it is when left out.
        public let help: String
    }

    public static let parameters: [Parameter] = [
        Parameter(name: "num_ctx", kind: .integer, help: "Context window, in tokens"),
        Parameter(name: "temperature", kind: .decimal, help: "Higher is more creative (0.8)"),
        Parameter(name: "top_p", kind: .decimal, help: "Nucleus sampling (0.9)"),
        Parameter(name: "top_k", kind: .integer, help: "Choose among the k likeliest (40)"),
        Parameter(name: "min_p", kind: .decimal, help: "Leave out unlikely tokens (0)"),
        Parameter(name: "typical_p", kind: .decimal, help: "Typical sampling (1)"),
        Parameter(name: "repeat_penalty", kind: .decimal, help: "Against repeating, 1 is off"),
        Parameter(name: "repeat_last_n", kind: .integer, help: "How far back to look (64), -1 is all"),
        Parameter(name: "presence_penalty", kind: .decimal, help: "Against tokens already used"),
        Parameter(name: "frequency_penalty", kind: .decimal, help: "Against tokens used often"),
        Parameter(name: "penalize_newline", kind: .boolean, help: "Penalize line breaks too"),
        Parameter(name: "num_predict", kind: .integer, help: "Most tokens to write, -1 is no limit"),
        Parameter(name: "num_keep", kind: .integer, help: "Tokens of the prompt to keep"),
        Parameter(name: "seed", kind: .integer, help: "Same seed, same answer"),
        Parameter(name: "stop", kind: .text, help: "Text that ends the answer; repeat for more"),
        Parameter(name: "num_batch", kind: .integer, help: "Prompt batch size"),
        Parameter(name: "num_gpu", kind: .integer, help: "Layers on the GPU"),
        Parameter(name: "main_gpu", kind: .integer, help: "Which GPU leads"),
        Parameter(name: "num_thread", kind: .integer, help: "Threads to use"),
        Parameter(name: "use_mmap", kind: .boolean, help: "Map the model into memory"),
        Parameter(name: "draft_num_predict", kind: .integer, help: "Tokens a draft model guesses"),
    ]

    /// Still read by old files, ignored by Ollama.
    private static let retired: Set<String> = [
        "mirostat", "mirostat_eta", "mirostat_tau", "tfs_z", "use_mlock", "numa", "vocab_only", "low_vram", "f16_kv", "logits_all",
    ]

    public static let roles = ["system", "user", "assistant"]
    public static let templateNames = [".System", ".Prompt", ".Response", ".Messages", ".Tools", ".Role", ".Content", ".Thinking"]

    /// Whether a file with a general name, such as `x.template`, is one.
    public static func looksLike(_ text: String) -> Bool {
        for line in text.prefix(20_000).split(whereSeparator: \.isNewline) {
            let line = line.drop(while: { $0 == " " || $0 == "\t" })
            if line.isEmpty || line.hasPrefix("#") { continue }
            let word = line.prefix { !$0.isWhitespace }.uppercased()
            // The first instruction is one of these, in capitals by custom.
            return ["FROM", "PARAMETER", "SYSTEM", "TEMPLATE"].contains(word) && line.hasPrefix(word)
        }
        return false
    }

    /// The name `ollama create` should give the model: a `# name:` comment at
    /// the top, or else the file's own name.
    public static func modelName(fileName: String, text: String) -> String {
        for line in text.split(whereSeparator: \.isNewline).prefix(10) {
            if let match = line.wholeMatch(of: /\s*#\s*name:\s*([A-Za-z0-9._\-\/:]+)\s*/) { return String(match.1) }
        }
        let allowed = String(fileName.map { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) ? $0 : "-" })
        let name = allowed.drop { !$0.isLetter && !$0.isNumber }
        return name.isEmpty ? "model" : String(name)
    }

    // MARK: Reading

    public static func scan(_ string: String) -> Scan {
        var reader = Reader(string)
        return reader.read()
    }

    private struct Reader {
        let text: NSString
        var scan = Scan()
        var index = 0
        var seen: Set<String> = []

        init(_ string: String) { text = string as NSString }

        private func unit(_ at: Int) -> unichar { at < text.length ? text.character(at: at) : 0 }
        private var atEnd: Bool { index >= text.length }
        private func isSpace(_ unit: unichar) -> Bool { unit == 32 || unit == 9 }
        private func isBreak(_ unit: unichar) -> Bool { unit == 10 || unit == 13 }

        private mutating func skipSpaces() {
            while isSpace(unit(index)) { index += 1 }
        }

        private var lineEnd: Int {
            var end = index
            while end < text.length, !isBreak(text.character(at: end)) { end += 1 }
            return end
        }

        private mutating func word() -> (String, NSRange) {
            let start = index
            while index < text.length, !isSpace(unit(index)), !isBreak(unit(index)) { index += 1 }
            let range = NSRange(location: start, length: index - start)
            return (text.substring(with: range), range)
        }

        private mutating func add(_ kind: TokenKind, _ range: NSRange) {
            if range.length > 0 { scan.tokens.append(Token(range: range, kind: kind)) }
        }

        private mutating func report(_ message: String, _ range: NSRange, isError: Bool = true) {
            scan.problems.append(Problem(range: range, isError: isError, message: message))
        }

        mutating func read() -> Scan {
            while !atEnd {
                skipSpaces()
                if isBreak(unit(index)) { index += 1; continue }
                if atEnd { break }
                if unit(index) == 35 { // #
                    let end = lineEnd
                    add(.comment, NSRange(location: index, length: end - index))
                    index = end
                    continue
                }
                instruction()
            }
            if scan.base == nil {
                report("A Modelfile needs a FROM line", NSRange(location: 0, length: min(1, text.length)))
            }
            return scan
        }

        private mutating func instruction() {
            let (name, range) = word()
            let upper = name.uppercased()
            guard Modelfile.instructions.contains(upper) else {
                report("“\(name)” isn’t an instruction", range)
                index = lineEnd
                return
            }
            add(.keyword, range)
            if ["SYSTEM", "TEMPLATE"].contains(upper), !seen.insert(upper).inserted {
                report("Only the last \(upper) counts", range, isError: false)
            }
            skipSpaces()
            switch upper {
            case "PARAMETER": parameter(after: range)
            case "MESSAGE": message(after: range)
            case "TEMPLATE": template(value(of: upper, after: range))
            case "FROM", "ADAPTER", "DRAFT":
                let value = value(of: upper, after: range)
                guard let value else { return }
                let path = text.substring(with: value.content)
                add(.link, value.whole)
                if upper == "FROM" { scan.base = path }
                if path.hasPrefix("./") || path.hasPrefix("../") || path.hasPrefix("/") || path.hasPrefix("~") {
                    scan.paths.append((path, value.content))
                }
            default:
                if let value = value(of: upper, after: range) { add(.string, value.whole) }
            }
        }

        private struct Value {
            /// With its quotes.
            var whole: NSRange
            var content: NSRange
        }

        /// `"""many lines"""`, `"one"`, or the rest of the line.
        private mutating func value(of instruction: String, after place: NSRange) -> Value? {
            let start = index
            if atEnd || isBreak(unit(index)) {
                report("\(instruction) needs a value", place)
                return nil
            }
            if unit(index) == 34, unit(index + 1) == 34, unit(index + 2) == 34 {
                let from = index + 3
                let close = text.range(of: "\"\"\"", options: .literal, range: NSRange(location: from, length: text.length - from))
                if close.location == NSNotFound {
                    report("This \"\"\" is never closed", NSRange(location: start, length: 3))
                    index = text.length
                    return Value(whole: NSRange(location: start, length: index - start), content: NSRange(location: from, length: index - from))
                }
                index = NSMaxRange(close)
                let whole = NSRange(location: start, length: index - start)
                // Nothing else belongs on the closing line.
                skipSpaces()
                if !atEnd, !isBreak(unit(index)) {
                    let end = lineEnd
                    report("Text after the closing \"\"\"", NSRange(location: index, length: end - index))
                    index = end
                }
                return Value(whole: whole, content: NSRange(location: from, length: close.location - from))
            }
            var end = lineEnd
            index = end
            while end > start, isSpace(unit(end - 1)) { end -= 1 }
            let whole = NSRange(location: start, length: end - start)
            var content = whole
            if unit(start) == 34 {
                if whole.length > 1, unit(end - 1) == 34 {
                    content = NSRange(location: start + 1, length: whole.length - 2)
                } else {
                    report("This quote is never closed", NSRange(location: start, length: 1))
                }
            }
            return Value(whole: whole, content: content)
        }

        private mutating func parameter(after place: NSRange) {
            let (name, range) = word()
            guard !name.isEmpty else { return report("PARAMETER needs a name and a value", place) }
            add(.property, range)
            let known = Modelfile.parameters.first { $0.name == name }
            if Modelfile.retired.contains(name) {
                report("Ollama no longer uses \(name)", range, isError: false)
            } else if known == nil {
                report("Unknown parameter “\(name)”", range, isError: false)
            }
            skipSpaces()
            guard let value = value(of: "PARAMETER \(name)", after: range) else { return }
            let content = text.substring(with: value.content)
            switch known?.kind {
            case .integer:
                add(.number, value.whole)
                if Int(content) == nil { report("\(name) takes a whole number", value.whole) }
            case .decimal:
                add(.number, value.whole)
                if Double(content) == nil { report("\(name) takes a number", value.whole) }
            case .boolean:
                add(.constant, value.whole)
                if !["true", "false", "0", "1"].contains(content.lowercased()) { report("\(name) takes true or false", value.whole) }
            case .text:
                add(.string, value.whole)
            case nil:
                add(Double(content) != nil ? .number : .string, value.whole)
            }
        }

        private mutating func message(after place: NSRange) {
            let (role, range) = word()
            guard !role.isEmpty else { return report("MESSAGE needs a role and a text", place) }
            add(.type, range)
            if !Modelfile.roles.contains(role) { report("The role is system, user or assistant", range) }
            skipSpaces()
            if let value = value(of: "MESSAGE", after: range) { add(.string, value.whole) }
        }

        /// Colors the quotes, the `{{ … }}` actions and the special tokens, and
        /// checks that every block is closed.
        private mutating func template(_ value: Value?) {
            guard let value else { return }
            let content = value.content, end = NSMaxRange(content)
            if content.location > value.whole.location {
                add(.string, NSRange(location: value.whole.location, length: content.location - value.whole.location))
            }
            var open: [(String, NSRange)] = []
            var at = content.location
            func found(_ marker: String, from: Int) -> Int? {
                let range = text.range(of: marker, options: .literal, range: NSRange(location: from, length: end - from))
                return range.location == NSNotFound ? nil : range.location
            }
            while at < end {
                if unit(at) == 123, unit(at + 1) == 123 { // {{
                    guard let close = found("}}", from: at + 2) else {
                        report("This {{ is never closed", NSRange(location: at, length: 2))
                        break
                    }
                    action(NSRange(location: at, length: close + 2 - at), open: &open)
                    at = close + 2
                } else if unit(at) == 60, unit(at + 1) == 124 || unit(at + 1) == 0xFF5C, // <| or <｜
                          let close = found(">", from: at + 2), close - at < 60 {
                    add(.tag, NSRange(location: at, length: close + 1 - at))
                    at = close + 1
                } else {
                    at += 1
                }
            }
            for (keyword, range) in open { report("This {{ \(keyword) }} has no {{ end }}", range) }
            if NSMaxRange(value.whole) > end {
                add(.string, NSRange(location: end, length: NSMaxRange(value.whole) - end))
            }
        }

        private var words: Regex<Substring> { #/"(?:\\.|[^"\\])*"|`[^`]*`|/\*[\s\S]*?\*/|\$[A-Za-z0-9_]*|(?:\.[A-Za-z_][A-Za-z0-9_]*)+|-?\b\d+\b|\b[A-Za-z_]+\b/# }
        private static let keywords: Set<String> = ["if", "else", "end", "range", "with", "define", "template", "block", "break", "continue"]
        private static let functions: Set<String> = [
            "and", "or", "not", "eq", "ne", "lt", "le", "gt", "ge", "len", "index", "slice", "print", "printf", "println", "json", "currentDate",
        ]

        private mutating func action(_ range: NSRange, open: inout [(String, NSRange)]) {
            let inside = text.substring(with: NSRange(location: range.location + 2, length: range.length - 4))
            add(.keyword, NSRange(location: range.location, length: 2))
            var first: String?
            for match in inside.matches(of: words) {
                let piece = String(match.output)
                let start = inside.utf16.distance(from: inside.startIndex, to: match.range.lowerBound)
                let place = NSRange(location: range.location + 2 + start, length: piece.utf16.count)
                let kind: TokenKind? = switch piece.first {
                case "\"", "`": .string
                case "/": .comment
                case "$": .constant
                case ".": .property
                case "-": .number
                default:
                    Self.keywords.contains(piece) ? .keyword : Self.functions.contains(piece) ? .function
                        : piece == "true" || piece == "false" || piece == "nil" ? .constant
                        : piece.allSatisfy(\.isNumber) ? .number : nil
                }
                if let kind { add(kind, place) }
                if first == nil, kind != .comment {
                    first = piece
                } else if first == "else", piece == "if" || piece == "with" {
                    // `else if` goes on with the same block.
                    continue
                }
            }
            add(.keyword, NSRange(location: NSMaxRange(range) - 2, length: 2))
            switch first {
            case "if", "range", "with", "define", "block": open.append((first!, range))
            case "end":
                if open.popLast() == nil { report("This {{ end }} closes nothing", range) }
            case "else":
                if open.isEmpty { report("This {{ else }} has no {{ if }}", range) }
            default: break
            }
        }
    }

    // MARK: Typing

    /// Values worth offering. Text has none.
    private static func values(of parameter: Parameter) -> [String] {
        switch parameter.name {
        case "num_ctx": ["4096", "8192", "16384", "32768", "65536", "131072"]
        case "temperature": ["0", "0.2", "0.7", "0.8", "1"]
        case "top_p": ["0.9", "0.95", "1"]
        case "top_k": ["20", "40", "100"]
        case "min_p": ["0", "0.05", "0.1"]
        case "repeat_penalty": ["1", "1.1", "1.2"]
        case "repeat_last_n": ["64", "256", "-1"]
        case "num_predict": ["-1", "512", "2048", "8192"]
        default: parameter.kind == .boolean ? ["true", "false"] : []
        }
    }

    /// What can be written where the cursor is: the start of the word being
    /// typed, in UTF-16, and the choices with what they mean.
    public static func completions(
        in string: String, at cursor: Int, models: [String] = []
    ) -> (start: Int, items: [(text: String, detail: String)]) {
        let text = string as NSString
        let cursor = min(cursor, text.length)
        let line = text.lineRange(for: NSRange(location: cursor, length: 0))
        let before = text.substring(with: NSRange(location: line.location, length: cursor - line.location))
        let word = String(before.reversed().prefix { !$0.isWhitespace && $0 != "{" && $0 != "}" }.reversed())
        let start = cursor - word.utf16.count
        let words = before.dropLast(word.count).split(whereSeparator: \.isWhitespace).map(String.init)

        // Inside a """ value only template names make sense.
        let quotes = text.substring(to: line.location).components(separatedBy: "\"\"\"").count - 1
        if quotes % 2 == 1 || before.contains("\"\"\"") {
            guard before.contains("{{"), word.hasPrefix(".") else { return (start, []) }
            return (start, templateNames.filter { $0.hasPrefix(word) }.map { ($0, "") })
        }
        if words.isEmpty {
            return (start, instructions.filter { !word.isEmpty && $0.hasPrefix(word.uppercased()) }.map { ($0, "") })
        }
        if words.count == 1, words[0].uppercased() == "PARAMETER" {
            return (start, parameters.filter { $0.name.hasPrefix(word) }.map { ($0.name, $0.help) })
        }
        if words.count == 1, words[0].uppercased() == "FROM" {
            // Anywhere in the name, as they're long: `qwen` finds `library/qwen:4b`.
            return (start, models.filter { word.isEmpty || $0.localizedCaseInsensitiveContains(word) }.map { ($0, "Installed model") })
        }
        if words.count == 2, words[0].uppercased() == "PARAMETER", let parameter = parameters.first(where: { $0.name == words[1] }) {
            return (start, values(of: parameter).filter { $0.hasPrefix(word) }.map { ($0, "") })
        }
        if words.count == 1, words[0].uppercased() == "MESSAGE" {
            return (start, roles.filter { $0.hasPrefix(word) }.map { ($0, "") })
        }
        return (start, [])
    }
}
