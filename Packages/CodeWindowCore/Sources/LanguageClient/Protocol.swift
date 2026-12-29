import Foundation

/// A place in a file. Both count from 0, and characters are UTF-16 units.
public struct Position: Codable, Hashable, Comparable, Sendable {
    public var line: Int
    public var character: Int

    public init(line: Int, character: Int) {
        self.line = line
        self.character = character
    }

    public static func < (first: Position, second: Position) -> Bool {
        (first.line, first.character) < (second.line, second.character)
    }
}

public struct PositionRange: Codable, Hashable, Sendable {
    public var start: Position
    public var end: Position

    public init(start: Position, end: Position) {
        self.start = start
        self.end = end
    }

    public func contains(_ position: Position) -> Bool { start <= position && position <= end }
}

public struct Location: Hashable, Sendable {
    public var url: URL
    public var range: PositionRange

    public init(url: URL, range: PositionRange) {
        self.url = url
        self.range = range
    }
}

public struct Edit: Codable, Equatable, Sendable {
    public var range: PositionRange
    public var newText: String

    public init(range: PositionRange, newText: String) {
        self.range = range
        self.newText = newText
    }
}

public struct Diagnostic: Codable, Equatable, Sendable {
    public enum Severity: Int, Codable, Sendable { case error = 1, warning, information, hint }

    public var range: PositionRange
    public var severity: Severity?
    public var code: JSONValue?
    public var source: String?
    public var message: String
    /// 1 means the code isn't used, 2 that it's deprecated.
    public var tags: [Int]?
    /// Passed back when asking for fixes.
    public var data: JSONValue?

    /// For problems that don't come from a language server.
    public init(message: String, code: String, range: PositionRange) {
        self.range = range
        self.message = message
        self.code = .string(code)
    }

    /// The right spelling of a name, when the message suggests one.
    /// TypeScript 7 doesn't offer it as a fix.
    public func suggestedSpelling(of name: String) -> String? {
        guard !name.isEmpty, message.contains("'\(name)'"),
              let match = message.firstMatch(of: /Did you mean (?:to write )?'([\p{L}_$][\p{L}\p{N}_$]*)'\?/) else { return nil }
        return String(match.1)
    }
}

public struct CompletionItem: Decodable, Equatable, Sendable {
    public var label: String
    public var kind: Int?
    public var detail: String?
    public var documentation: Markup?
    public var sortText: String?
    public var filterText: String?
    public var insertText: String?
    public var insertTextFormat: Int?
    public var textEdit: CompletionEdit?
    public var additionalTextEdits: [Edit]?
    public var labelDetails: LabelDetails?
    public var tags: [Int]?
    public var preselect: Bool?
    /// Everything the server sent, to give back when asking for more.
    public var raw: JSONValue

    public struct LabelDetails: Codable, Equatable, Sendable {
        public var detail: String?
        public var description: String?
    }

    /// Either one range, or two for inserting and replacing.
    public struct CompletionEdit: Codable, Equatable, Sendable {
        public var newText: String
        public var range: PositionRange?
        public var insert: PositionRange?
        public var replace: PositionRange?
        public var target: PositionRange? { range ?? insert }
    }

    private enum Key: String, CodingKey {
        case label, kind, detail, documentation, sortText, filterText, insertText, insertTextFormat, textEdit,
             additionalTextEdits, labelDetails, tags, preselect
    }

    /// A completion that doesn't come from a server.
    public init(label: String, kind: Int, detail: String? = nil, snippet: String? = nil) {
        insertText = snippet
        insertTextFormat = snippet == nil ? nil : 2
        self.label = label
        self.kind = kind
        self.detail = detail
        raw = .null
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        label = try values.decode(String.self, forKey: .label)
        kind = try values.decodeIfPresent(Int.self, forKey: .kind)
        detail = try values.decodeIfPresent(String.self, forKey: .detail)
        documentation = try? values.decodeIfPresent(Markup.self, forKey: .documentation)
        sortText = try values.decodeIfPresent(String.self, forKey: .sortText)
        filterText = try values.decodeIfPresent(String.self, forKey: .filterText)
        insertText = try values.decodeIfPresent(String.self, forKey: .insertText)
        insertTextFormat = try values.decodeIfPresent(Int.self, forKey: .insertTextFormat)
        textEdit = try? values.decodeIfPresent(CompletionEdit.self, forKey: .textEdit)
        additionalTextEdits = try values.decodeIfPresent([Edit].self, forKey: .additionalTextEdits)
        labelDetails = try values.decodeIfPresent(LabelDetails.self, forKey: .labelDetails)
        tags = try values.decodeIfPresent([Int].self, forKey: .tags)
        preselect = try values.decodeIfPresent(Bool.self, forKey: .preselect)
        raw = try JSONValue(from: decoder)
    }

    /// What to type, and where the cursor goes in it. Templates such as
    /// `log($1)` lose their marks.
    public var insertion: (text: String, cursor: Int) {
        let text = textEdit?.newText ?? insertText ?? label
        return insertTextFormat == 2 ? Snippet.plain(text) : (text, text.utf16.count)
    }
}

public struct CompletionList: Decodable, Equatable, Sendable {
    public var isIncomplete = false
    public var items: [CompletionItem] = []

    private struct Object: Decodable {
        var isIncomplete: Bool?
        var items: [CompletionItem]
    }

    public init() {}

    /// Servers answer with a list, an object around a list, or nothing.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { return }
        if let object = try? container.decode(Object.self) {
            isIncomplete = object.isIncomplete ?? false
            items = object.items
        } else {
            items = try container.decode([CompletionItem].self)
        }
    }
}

/// Text that can be plain or Markdown, in the several shapes servers use.
public struct Markup: Decodable, Equatable, Sendable {
    public var text: String

    private struct Object: Decodable {
        var value: String
        var language: String?
        var kind: String?
        var text: String { language.map { "```\($0)\n\(value)\n```" } ?? value }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) { self.text = text }
        else if let object = try? container.decode(Object.self) { text = object.text }
        else { text = try container.decode([Markup].self).map(\.text).joined(separator: "\n\n") }
    }
}

public struct Hover: Decodable, Equatable, Sendable {
    public var contents: Markup
    public var range: PositionRange?
}

/// The call being written, and which of its parameters.
public struct Signature: Equatable, Sendable {
    public var label: String
    /// The parameter's place in the label, in UTF-16 units.
    public var activeRange: NSRange?

    /// Reads the answer to `textDocument/signatureHelp`.
    public init?(_ result: JSONValue) {
        func int(_ value: JSONValue?) -> Int? {
            if case .number(let number) = value { Int(number) } else { nil }
        }
        guard case .array(let signatures) = result["signatures"], !signatures.isEmpty else { return nil }
        let chosen = signatures[min(max(int(result["activeSignature"]) ?? 0, 0), signatures.count - 1)]
        guard case .string(let label) = chosen["label"] else { return nil }
        self.label = label
        guard case .array(let parameters) = chosen["parameters"],
              let active = int(chosen["activeParameter"]) ?? int(result["activeParameter"]) ?? Optional(0),
              parameters.indices.contains(active) else { return }
        // Given as its text, or as where it is.
        switch parameters[active]["label"] {
        case .string(let name):
            let range = (label as NSString).range(of: name)
            if range.location != NSNotFound { activeRange = range }
        case .array(let ends):
            if ends.count == 2, let start = int(ends[0]), let end = int(ends[1]), start <= end, end <= label.utf16.count {
                activeRange = NSRange(location: start, length: end - start)
            }
        default: break
        }
    }
}

/// One result or several, as locations or links.
struct Locations: Decodable, Sendable {
    var all: [Location] = []

    private struct Object: Decodable {
        var uri: String?
        var range: PositionRange?
        var targetUri: String?
        var targetSelectionRange: PositionRange?

        var location: Location? {
            guard let uri = uri ?? targetUri, let url = URL(string: uri), url.isFileURL,
                  let range = range ?? targetSelectionRange else { return nil }
            return Location(url: .file(url), range: range)
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { return }
        if let object = try? container.decode(Object.self) { all = [object.location].compactMap(\.self) }
        else { all = try container.decode([Object].self).compactMap(\.location) }
    }
}

public struct Symbol: Equatable, Sendable, Identifiable {
    public var name: String
    public var kind: Int
    /// The class or module it's in.
    public var container: String?
    /// Nil for a symbol of the file that was asked about.
    public var url: URL?
    public var range: PositionRange
    /// How deep it's nested in other symbols.
    public var depth = 0
    /// All of it, when the server says.
    public var extent: PositionRange?

    public init(name: String, kind: Int, container: String? = nil, url: URL? = nil, range: PositionRange, depth: Int = 0, extent: PositionRange? = nil) {
        self.extent = extent
        self.name = name
        self.kind = kind
        self.container = container
        self.url = url
        self.range = range
        self.depth = depth
    }

    public var id: String { "\(url?.path ?? "") \(range.start.line):\(range.start.character) \(name)" }
}

struct SymbolItem: Decodable, Sendable {
    struct Place: Decodable, Sendable { var uri: String; var range: PositionRange? }

    var name: String
    var kind: Int
    var containerName: String?
    var location: Place?
    var selectionRange: PositionRange?
    var range: PositionRange?
    var children: [SymbolItem]?

    func symbols(depth: Int = 0, container: String? = nil) -> [Symbol] {
        guard let start = selectionRange ?? location?.range ?? location.map({ _ in PositionRange(start: .init(line: 0, character: 0), end: .init(line: 0, character: 0)) })
        else { return [] }
        let own = Symbol(name: name, kind: kind, container: containerName ?? container,
                         url: location.flatMap { URL(string: $0.uri) }.map { .file($0) }, range: start, depth: depth,
                         extent: range ?? location?.range)
        return [own] + (children ?? []).flatMap { $0.symbols(depth: depth + 1, container: name) }
    }
}

/// Changes to several files, such as from renaming.
public struct WorkspaceEdit: Decodable, Equatable, Sendable {
    public var edits: [URL: [Edit]] = [:]
    /// It also wants to create, rename or delete files, which isn't supported.
    public var hasFileOperations = false

    public init(edits: [URL: [Edit]]) { self.edits = edits }

    private struct Object: Decodable {
        struct DocumentEdit: Decodable {
            struct Document: Decodable { var uri: String }
            var textDocument: Document?
            var edits: [Edit]?
            var kind: String?
        }
        var changes: [String: [Edit]]?
        var documentChanges: [DocumentEdit]?
    }

    public init(from decoder: any Decoder) throws {
        let object = try Object(from: decoder)
        func add(_ uri: String, _ new: [Edit]) {
            if let url = URL(string: uri), url.isFileURL { edits[.file(url), default: []] += new }
        }
        if let changes = object.documentChanges {
            for change in changes {
                if change.kind != nil { hasFileOperations = true }
                if let document = change.textDocument, let edits = change.edits { add(document.uri, edits) }
            }
        } else {
            for (uri, edits) in object.changes ?? [:] { add(uri, edits) }
        }
    }
}

public struct CodeAction: Decodable, Equatable, Sendable {
    public var title: String
    public var kind: String?
    public var edit: WorkspaceEdit?
    public var isPreferred: Bool?
    public var raw: JSONValue

    private enum Key: String, CodingKey { case title, kind, edit, isPreferred }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        title = try values.decode(String.self, forKey: .title)
        kind = try values.decodeIfPresent(String.self, forKey: .kind)
        edit = try values.decodeIfPresent(WorkspaceEdit.self, forKey: .edit)
        isPreferred = try values.decodeIfPresent(Bool.self, forKey: .isPreferred)
        raw = try JSONValue(from: decoder)
    }
}

extension URL {
    /// The same file always gets the same URL, however a server wrote it.
    static func file(_ url: URL) -> URL { URL(filePath: url.path(percentEncoded: false), directoryHint: .notDirectory) }
}

/// Code templates, which some servers send even when told not to.
public enum Snippet {
    /// Turns `for (${1:item} of $2) {$0}` into plain text. The cursor goes to
    /// the first place to fill in.
    public static func plain(_ template: String) -> (text: String, cursor: Int) {
        var output = "", places: [Int: Int] = [:]
        var rest = Substring(template)

        func parse(until end: Character?) {
            while let character = rest.first {
                if character == end { return }
                rest.removeFirst()
                if character == "\\", let next = rest.first { output.append(next); rest.removeFirst(); continue }
                guard character == "$" else { output.append(character); continue }
                let isBraced = rest.first == "{"
                if isBraced { rest.removeFirst() }
                let digits = rest.prefix { $0.isNumber }
                rest = rest.dropFirst(digits.count)
                if let number = Int(digits), places[number] == nil { places[number] = output.utf16.count }
                guard isBraced else { if digits.isEmpty { output.append("$") }; continue }
                if digits.isEmpty { rest = rest.drop { $0.isLetter || $0 == "_" } }
                if rest.first == ":" { rest.removeFirst(); parse(until: "}") }
                else if rest.first == "|" {
                    // A choice: take the first one.
                    rest.removeFirst()
                    output += rest.prefix { $0 != "," && $0 != "|" }
                    rest = rest.drop { $0 != "}" }
                }
                if rest.first == "}" { rest.removeFirst() }
            }
        }
        parse(until: nil)
        let first = places.keys.filter { $0 > 0 }.min().flatMap { places[$0] } ?? places[0]
        return (output, first ?? output.utf16.count)
    }
}
