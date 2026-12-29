import Foundation
import Synchronization

/// A running language server.
///
/// Edits and questions can be sent at any time and arrive in order. What a
/// server doesn't support simply has no results.
public final class LanguageServer: Sendable {
    public struct Command: Sendable {
        public var executable: URL
        public var arguments: [String]
        public var environment: [String: String]
        /// Sent when starting.
        public var options: JSONValue = [:]
        /// Settings by section, which the server asks for later.
        public var settings: [String: JSONValue] = [:]

        public init(
            executable: URL, arguments: [String], environment: [String: String], options: JSONValue = [:],
            settings: [String: JSONValue] = [:]
        ) {
            self.executable = executable
            self.arguments = arguments
            self.environment = environment
            self.options = options
            self.settings = settings
        }
    }

    public enum Event: Sendable {
        /// Errors the server found by itself.
        case diagnostics(URL, [Diagnostic])
        /// Earlier diagnostics may be old, such as after another file changed.
        case shouldRefresh
        case closed
    }

    private let connection: Connection
    private let capabilities: JSONValue
    private let versions = Mutex<[String: Int]>([:])

    public var processID: Int32 { connection.processID }

    /// Starts a server and waits until it's ready.
    public static func start(
        _ command: Command, in folder: URL, onEvent: @escaping @Sendable (Event) -> Void
    ) async throws -> LanguageServer {
        let connection = try Connection(
            executable: command.executable, arguments: command.arguments, environment: command.environment, folder: folder,
            onNotification: { method, data in
                guard method == "textDocument/publishDiagnostics",
                      let params = try? JSONDecoder().decode(Notification<PublishedDiagnostics>.self, from: data).params,
                      let url = URL(string: params.uri), url.isFileURL else { return }
                onEvent(.diagnostics(.file(url), params.diagnostics))
            },
            onRequest: { method, data in
                switch method {
                case "workspace/configuration":
                    // An empty object, never null: the CSS server fails on that.
                    let items = (try? JSONDecoder().decode(Notification<ConfigurationRequest>.self, from: data))?.params.items ?? []
                    return .array(items.map { command.settings[$0.section ?? ""] ?? [:] })
                case "workspace/diagnostic/refresh":
                    onEvent(.shouldRefresh)
                    return nil
                case "workspace/applyEdit": return ["applied": false]
                default: return nil
                }
            },
            onClose: { onEvent(.closed) })

        let folderValue: JSONValue = ["uri": .string(folder.uri), "name": .string(folder.lastPathComponent)]
        let result = try await connection.request("initialize", JSONValue.object([
            "processId": .number(Double(ProcessInfo.processInfo.processIdentifier)),
            "clientInfo": ["name": "Code Window"],
            "rootUri": .string(folder.uri), "workspaceFolders": [folderValue],
            "initializationOptions": command.options, "capabilities": Self.clientCapabilities,
        ]), as: JSONValue.self)
        connection.notify("initialized", JSONValue.object([:]))
        if !command.settings.isEmpty {
            connection.notify("workspace/didChangeConfiguration", ["settings": JSONValue.object(command.settings)])
        }
        return LanguageServer(connection: connection, capabilities: result["capabilities"] ?? [:])
    }

    private init(connection: Connection, capabilities: JSONValue) {
        self.connection = connection
        self.capabilities = capabilities
    }

    private struct Notification<Params: Decodable>: Decodable { let params: Params }
    private struct PublishedDiagnostics: Decodable { let uri: String; let diagnostics: [Diagnostic] }
    private struct ConfigurationRequest: Decodable {
        struct Item: Decodable { let section: String? }
        let items: [Item]
    }

    private static let clientCapabilities: JSONValue = [
        "general": ["positionEncodings": ["utf-16"]],
        "workspace": [
            "configuration": true, "workspaceFolders": true, "didChangeConfiguration": ["dynamicRegistration": true],
            "didChangeWatchedFiles": ["dynamicRegistration": true], "diagnostics": ["refreshSupport": true],
            "workspaceEdit": ["documentChanges": true], "symbol": [:], "fileOperations": ["willRename": true],
        ],
        "textDocument": [
            "synchronization": ["didSave": true],
            "completion": [
                "contextSupport": true,
                "completionItem": [
                    // The web servers offer no completions at all without it.
                    // `Snippet` turns templates into plain text.
                    "snippetSupport": true, "documentationFormat": ["markdown", "plaintext"], "labelDetailsSupport": true,
                    "deprecatedSupport": true, "tagSupport": ["valueSet": [1]],
                    "resolveSupport": ["properties": ["documentation", "detail", "additionalTextEdits"]],
                ],
            ],
            "hover": ["contentFormat": ["markdown", "plaintext"]],
            "signatureHelp": ["signatureInformation": [
                "parameterInformation": ["labelOffsetSupport": true], "activeParameterSupport": true,
            ]],
            "definition": ["linkSupport": true], "references": [:], "formatting": [:],
            "documentSymbol": ["hierarchicalDocumentSymbolSupport": true],
            "rename": ["prepareSupport": true],
            "publishDiagnostics": ["tagSupport": ["valueSet": [1, 2]]],
            "diagnostic": ["dynamicRegistration": false, "tagSupport": ["valueSet": [1, 2]]],
            "codeAction": [
                "codeActionLiteralSupport": ["codeActionKind": ["valueSet": ["quickfix", "refactor", "source"]]],
                "resolveSupport": ["properties": ["edit"]], "dataSupport": true, "isPreferredSupport": true,
            ],
        ],
        "window": ["workDoneProgress": false],
    ]

    public func supports(_ name: String) -> Bool {
        switch capabilities[name + "Provider"] {
        case nil, .null, .bool(false): false
        default: true
        }
    }

    /// Characters after which completions are worth showing.
    public var completionTriggers: Set<Character> {
        guard case .array(let values) = capabilities["completionProvider"]?["triggerCharacters"] else { return [] }
        return Set(values.compactMap { if case .string(let text) = $0 { text.first } else { nil } })
    }

    // MARK: Files

    private struct Document: Encodable { var uri: String; var languageId: String?; var version: Int?; var text: String? }
    private struct DocumentParams: Encodable { var textDocument: Document }

    public func open(_ url: URL, language: String, text: String) {
        versions.withLock { $0[url.uri] = 1 }
        connection.notify("textDocument/didOpen", DocumentParams(textDocument: Document(uri: url.uri, languageId: language, version: 1, text: text)))
    }

    /// Tells the server about one edit. The range is the one before it.
    public func change(_ url: URL, _ edit: Edit) {
        struct Change: Encodable { let range: PositionRange; let text: String }
        struct Params: Encodable { let textDocument: Document; let contentChanges: [Change] }
        let version = versions.withLock { versions -> Int? in
            guard let old = versions[url.uri] else { return nil }
            versions[url.uri] = old + 1
            return old + 1
        }
        guard let version else { return }
        connection.notify("textDocument/didChange", Params(
            textDocument: Document(uri: url.uri, version: version), contentChanges: [Change(range: edit.range, text: edit.newText)]))
    }

    public func save(_ url: URL) { connection.notify("textDocument/didSave", DocumentParams(textDocument: Document(uri: url.uri))) }

    public func close(_ url: URL) {
        guard versions.withLock({ $0.removeValue(forKey: url.uri) }) != nil else { return }
        connection.notify("textDocument/didClose", DocumentParams(textDocument: Document(uri: url.uri)))
    }

    /// The changes that keep imports working when a file or folder moves.
    public func willMove(_ old: URL, to new: URL) async throws -> WorkspaceEdit? {
        guard capabilities["workspace"]?["fileOperations"]?["willRename"] != nil else { return nil }
        struct File: Encodable { let oldUri: String; let newUri: String }
        struct Params: Encodable { let files: [File] }
        return try await connection.request(
            "workspace/willRenameFiles", Params(files: [File(oldUri: old.uri, newUri: new.uri)]), as: WorkspaceEdit?.self)
    }

    public enum FileEvent: Int, Codable, Sendable { case created = 1, changed, deleted }

    /// Tells the server about files changed by others.
    public func filesDidChange(_ files: [(url: URL, event: FileEvent)]) {
        struct Change: Encodable { let uri: String; let type: FileEvent }
        connection.notify("workspace/didChangeWatchedFiles", ["changes": files.map { Change(uri: $0.url.uri, type: $0.event) }])
    }

    // MARK: Questions

    private struct PlaceParams: Encodable {
        struct Context: Encodable { var includeDeclaration: Bool?; var triggerKind: Int?; var triggerCharacter: String? }
        var textDocument: Document
        var position: Position
        var context: Context?
        var newName: String?
    }

    /// Errors and warnings in a file, or nil if the server reports them by itself.
    public func diagnostics(_ url: URL) async throws -> [Diagnostic]? {
        struct Report: Decodable, Sendable { let items: [Diagnostic]? }
        guard supports("diagnostic") else { return nil }
        return try await connection.request("textDocument/diagnostic", DocumentParams(textDocument: Document(uri: url.uri)), as: Report.self).items ?? []
    }

    public func completions(_ url: URL, at position: Position, trigger: Character? = nil) async throws -> CompletionList {
        guard supports("completion") else { return CompletionList() }
        return try await connection.request("textDocument/completion", PlaceParams(
            textDocument: Document(uri: url.uri), position: position,
            context: .init(triggerKind: trigger == nil ? 1 : 2, triggerCharacter: trigger.map(String.init))), as: CompletionList.self)
    }

    /// Fills in what the list left out, such as the import a completion needs.
    public func resolve(_ item: CompletionItem) async throws -> CompletionItem {
        guard case .bool(true) = capabilities["completionProvider"]?["resolveProvider"] else { return item }
        return try await connection.request("completionItem/resolve", item.raw, as: CompletionItem.self)
    }

    public func hover(_ url: URL, at position: Position) async throws -> Hover? {
        guard supports("hover") else { return nil }
        return try await connection.request("textDocument/hover", PlaceParams(textDocument: Document(uri: url.uri), position: position), as: Hover?.self)
    }

    public func signature(_ url: URL, at position: Position) async throws -> Signature? {
        guard supports("signatureHelp") else { return nil }
        let result = try await connection.request("textDocument/signatureHelp", PlaceParams(textDocument: Document(uri: url.uri), position: position), as: JSONValue.self)
        return Signature(result)
    }

    public func definition(_ url: URL, at position: Position) async throws -> [Location] {
        guard supports("definition") else { return [] }
        return try await connection.request("textDocument/definition", PlaceParams(textDocument: Document(uri: url.uri), position: position), as: Locations.self).all
    }

    public func references(_ url: URL, at position: Position) async throws -> [Location] {
        guard supports("references") else { return [] }
        return try await connection.request("textDocument/references", PlaceParams(
            textDocument: Document(uri: url.uri), position: position, context: .init(includeDeclaration: true)), as: Locations.self).all
    }

    public func rename(_ url: URL, at position: Position, to name: String) async throws -> WorkspaceEdit? {
        guard supports("rename") else { return nil }
        return try await connection.request("textDocument/rename", PlaceParams(
            textDocument: Document(uri: url.uri), position: position, newName: name), as: WorkspaceEdit?.self)
    }

    public func symbols(in url: URL) async throws -> [Symbol] {
        guard supports("documentSymbol") else { return [] }
        return try await connection.request("textDocument/documentSymbol", DocumentParams(textDocument: Document(uri: url.uri)), as: [SymbolItem]?.self)?
            .flatMap { $0.symbols() } ?? []
    }

    /// Classes, functions and so on in the whole project, by name.
    public func symbols(named query: String) async throws -> [Symbol] {
        guard supports("workspaceSymbol") else { return [] }
        return try await connection.request("workspace/symbol", ["query": query], as: [SymbolItem]?.self)?.flatMap { $0.symbols() } ?? []
    }

    /// Ways to fix the problems in a range.
    public func fixes(_ url: URL, in range: PositionRange, for problems: [Diagnostic]) async throws -> [CodeAction] {
        struct Context: Encodable { let diagnostics: [Diagnostic]; let only: [String]?; let triggerKind = 1 }
        struct Params: Encodable { let textDocument: Document; let range: PositionRange; let context: Context }
        guard supports("codeAction") else { return [] }
        return try await connection.request("textDocument/codeAction", Params(
            textDocument: Document(uri: url.uri), range: range, context: Context(diagnostics: problems, only: ["quickfix"])), as: [CodeAction]?.self) ?? []
    }

    /// The changes a fix makes. Some servers only work them out when asked.
    public func edit(for action: CodeAction) async throws -> WorkspaceEdit? {
        if let edit = action.edit { return edit }
        guard case .bool(true) = capabilities["codeActionProvider"]?["resolveProvider"] else { return nil }
        return try await connection.request("codeAction/resolve", action.raw, as: CodeAction.self).edit
    }

    public func format(_ url: URL, tabSize: Int, usesSpaces: Bool) async throws -> [Edit] {
        struct Options: Encodable { let tabSize: Int; let insertSpaces: Bool }
        struct Params: Encodable { let textDocument: Document; let options: Options }
        guard supports("documentFormatting") else { return [] }
        return try await connection.request("textDocument/formatting", Params(
            textDocument: Document(uri: url.uri), options: Options(tabSize: tabSize, insertSpaces: usesSpaces)), as: [Edit]?.self) ?? []
    }

    public func stop() { connection.close() }
}

extension URL {
    /// Without a slash at the end, which some servers take for another folder.
    var uri: String { URL.file(self).absoluteString }
}
