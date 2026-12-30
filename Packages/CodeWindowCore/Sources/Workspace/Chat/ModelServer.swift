import Foundation

/// A server that runs models: Ollama, or one that speaks OpenAI's API.
public struct ModelServer: Sendable, Equatable, Codable, Identifiable {
    public enum Kind: String, Sendable, Codable, CaseIterable { case ollama, openAI }

    public var id: UUID
    public var name: String
    public var kind: Kind
    /// Ollama's is its root; an OpenAI one usually ends in `/v1`.
    public var address: String

    public init(id: UUID = UUID(), name: String, kind: Kind, address: String) {
        self.id = id
        self.name = name
        self.kind = kind
        self.address = address
    }

    public static let ollama = ModelServer(
        id: UUID(uuidString: "00000000-0000-0000-0000-00000000011A")!, name: "Ollama", kind: .ollama,
        address: "http://127.0.0.1:11434")

    public var url: URL? {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: trimmed), ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil else { return nil }
        return url
    }

    /// Whether what's sent stays on this Mac.
    public var isOnThisMac: Bool {
        ["localhost", "127.0.0.1", "::1"].contains(url?.host()?.lowercased())
    }
}

public struct ModelInfo: Sendable, Equatable, Identifiable {
    public var name: String
    /// The most it can take in, when the server says.
    public var contextLength: Int?
    public var usesTools = true
    /// Ollama passes some models on to its own servers.
    public var isElsewhere = false
    /// Bytes on disk.
    public var size: Int64 = 0
    public var id: String { name }

    public init(name: String) { self.name = name }
}

/// A model Ollama has in memory.
public struct LoadedModel: Sendable, Equatable, Identifiable {
    public let name: String
    public let bytes: Int64
    public let bytesOnGPU: Int64
    public let contextLength: Int?
    public var id: String { name }
}

/// Talks to a model server.
public struct ModelClient: ChatClient {
    public let server: ModelServer
    let key: String?

    public init(server: ModelServer, key: String? = nil) {
        self.server = server
        self.key = key?.isEmpty == true ? nil : key
    }

    // MARK: Models

    public func models() async throws -> [ModelInfo] {
        switch server.kind {
        case .ollama:
            let list = try await object(request("api/tags"))
            return (list["models"] as? [[String: Any]] ?? []).compactMap { entry in
                guard let name = entry["name"] as? String else { return nil }
                var info = ModelInfo(name: name)
                info.size = (entry["size"] as? NSNumber)?.int64Value ?? 0
                info.isElsewhere = entry["remote_host"] != nil || name.hasSuffix("cloud")
                return info
            }.sorted { $0.name < $1.name }
        case .openAI:
            let list = try await object(request("models"))
            return (list["data"] as? [[String: Any]] ?? []).compactMap { ($0["id"] as? String).map(ModelInfo.init) }
                .sorted { $0.name < $1.name }
        }
    }

    /// What Ollama knows about one model. Others are returned as they came.
    public func details(of model: ModelInfo) async throws -> ModelInfo {
        guard server.kind == .ollama else { return model }
        let shown = try await object(request("api/show", body: ["model": model.name]))
        var info = model
        if let capabilities = shown["capabilities"] as? [String] { info.usesTools = capabilities.contains("tools") }
        info.contextLength = (shown["model_info"] as? [String: Any])?.first { $0.key.hasSuffix(".context_length") }
            .flatMap { ($0.value as? NSNumber)?.intValue }
        if shown["remote_host"] != nil { info.isElsewhere = true }
        return info
    }

    public func loaded() async throws -> [LoadedModel] {
        let list = try await object(request("api/ps"))
        return (list["models"] as? [[String: Any]] ?? []).compactMap { entry in
            guard let name = entry["name"] as? String else { return nil }
            return LoadedModel(
                name: name, bytes: (entry["size"] as? NSNumber)?.int64Value ?? 0,
                bytesOnGPU: (entry["size_vram"] as? NSNumber)?.int64Value ?? 0,
                contextLength: (entry["context_length"] as? NSNumber)?.intValue)
        }
    }

    public func unload(_ model: String) async throws {
        _ = try await object(request("api/generate", body: ["model": model, "keep_alive": 0]))
    }

    // MARK: Chat

    public func reply(
        to messages: [ChatMessage], tools: [ToolSpec], model: String, contextLength: Int
    ) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let body = server.kind == .ollama
                        ? Self.ollamaBody(messages, tools: tools, model: model, contextLength: contextLength)
                        : Self.openAIBody(messages, tools: tools, model: model)
                    var request = try request(server.kind == .ollama ? "api/chat" : "chat/completions", body: body)
                    // A large model can take minutes to load and read a long prompt.
                    request.timeoutInterval = 600
                    let (bytes, response) = try await URLSession.shared.bytes(for: request, delegate: StayPut())
                    if let status = (response as? HTTPURLResponse)?.statusCode, status >= 300 {
                        var text = ""
                        for try await line in bytes.lines where text.utf8.count < 4000 { text += line }
                        throw Self.failure(status, text)
                    }
                    var decoder = ReplyDecoder(kind: server.kind)
                    for try await line in bytes.lines {
                        for event in try decoder.read(line) { continuation.yield(event) }
                    }
                    for event in decoder.finish() { continuation.yield(event) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func ollamaBody(_ messages: [ChatMessage], tools: [ToolSpec], model: String, contextLength: Int) -> [String: Any] {
        var body: [String: Any] = ["model": model, "stream": true, "options": ["num_ctx": contextLength]]
        body["messages"] = messages.map { message -> [String: Any] in
            var entry: [String: Any] = ["role": message.role.rawValue, "content": message.text]
            if message.role == .tool { entry["tool_name"] = message.toolName }
            if !message.toolCalls.isEmpty {
                entry["tool_calls"] = message.toolCalls.map { ["function": ["name": $0.name, "arguments": $0.values]] }
            }
            return entry
        }
        if !tools.isEmpty { body["tools"] = tools.map(\.json) }
        return body
    }

    static func openAIBody(_ messages: [ChatMessage], tools: [ToolSpec], model: String) -> [String: Any] {
        var body: [String: Any] = ["model": model, "stream": true, "stream_options": ["include_usage": true]]
        body["messages"] = messages.map { message -> [String: Any] in
            var entry: [String: Any] = ["role": message.role.rawValue, "content": message.text]
            if message.role == .tool { entry["tool_call_id"] = message.callID }
            if !message.toolCalls.isEmpty {
                entry["tool_calls"] = message.toolCalls.map {
                    ["id": $0.id, "type": "function", "function": ["name": $0.name, "arguments": $0.arguments]] as [String: Any]
                }
            }
            return entry
        }
        if !tools.isEmpty { body["tools"] = tools.map(\.json) }
        return body
    }

    // MARK: Requests

    func request(_ path: String, body: [String: Any]? = nil) throws -> URLRequest {
        guard let url = server.url else { throw ChatFailure("“\(server.address)” isn’t an http or https address.") }
        var request = URLRequest(url: url.appending(path: path))
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    private func object(_ request: URLRequest) async throws -> [String: Any] {
        var request = request
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request, delegate: StayPut())
        if let status = (response as? HTTPURLResponse)?.statusCode, status >= 300 {
            throw Self.failure(status, String(decoding: data.prefix(4000), as: UTF8.self))
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ChatFailure("The server didn’t answer with JSON.")
        }
        return object
    }

    static func failure(_ status: Int, _ text: String) -> ChatFailure {
        let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
        let detail = object?["error"] as? String ?? (object?["error"] as? [String: Any])?["message"] as? String
        return ChatFailure("The server answered \(status). \(detail ?? String(text.prefix(300)))")
    }
}

/// Redirects aren't followed, so a key never goes anywhere it wasn't meant to.
private final class StayPut: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}

/// Reads a streamed reply, line by line.
struct ReplyDecoder {
    let kind: ModelServer.Kind
    /// OpenAI sends a call in pieces, told apart by their index.
    private var parts: [Int: (id: String, name: String, arguments: String)] = [:]

    init(kind: ModelServer.Kind) { self.kind = kind }

    mutating func read(_ line: String) throws -> [ChatEvent] {
        var line = line[...]
        if kind == .openAI {
            guard line.hasPrefix("data:") else { return [] }
            line = line.dropFirst(5).drop { $0 == " " }
            if line == "[DONE]" { return finish() }
        }
        guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return [] }
        if let error = object["error"] {
            throw ChatFailure(error as? String ?? (error as? [String: Any])?["message"] as? String ?? "The server reported an error.")
        }
        return kind == .ollama ? ollama(object) : openAI(object)
    }

    private func ollama(_ object: [String: Any]) -> [ChatEvent] {
        var events: [ChatEvent] = []
        let message = object["message"] as? [String: Any]
        if let thinking = message?["thinking"] as? String, !thinking.isEmpty { events.append(.thinking(thinking)) }
        if let text = message?["content"] as? String, !text.isEmpty { events.append(.text(text)) }
        for call in message?["tool_calls"] as? [[String: Any]] ?? [] {
            guard let function = call["function"] as? [String: Any], let name = function["name"] as? String else { continue }
            let data = try? JSONSerialization.data(withJSONObject: function["arguments"] as? [String: Any] ?? [:], options: .sortedKeys)
            let arguments = String(decoding: data ?? Data("{}".utf8), as: UTF8.self)
            events.append(.call(ToolCall(id: call["id"] as? String ?? UUID().uuidString, name: name, arguments: arguments)))
        }
        if object["done"] as? Bool == true {
            events.append(.usage(TokenUsage(
                prompt: object["prompt_eval_count"] as? Int ?? 0, reply: object["eval_count"] as? Int ?? 0)))
            if object["done_reason"] as? String == "length" { events.append(.cutOff) }
        }
        return events
    }

    private mutating func openAI(_ object: [String: Any]) -> [ChatEvent] {
        var events: [ChatEvent] = []
        let choice = (object["choices"] as? [[String: Any]])?.first
        let delta = choice?["delta"] as? [String: Any]
        if let thinking = (delta?["reasoning_content"] ?? delta?["reasoning"]) as? String, !thinking.isEmpty {
            events.append(.thinking(thinking))
        }
        if let text = delta?["content"] as? String, !text.isEmpty { events.append(.text(text)) }
        for piece in delta?["tool_calls"] as? [[String: Any]] ?? [] {
            let index = piece["index"] as? Int ?? 0
            var part = parts[index] ?? ("", "", "")
            if let id = piece["id"] as? String, !id.isEmpty { part.id = id }
            let function = piece["function"] as? [String: Any]
            if let name = function?["name"] as? String, !name.isEmpty { part.name = name }
            part.arguments += function?["arguments"] as? String ?? ""
            parts[index] = part
        }
        if choice?["finish_reason"] as? String == "length" { events.append(.cutOff) }
        if let usage = object["usage"] as? [String: Any] {
            events.append(.usage(TokenUsage(
                prompt: usage["prompt_tokens"] as? Int ?? 0, reply: usage["completion_tokens"] as? Int ?? 0)))
        }
        return events
    }

    /// The calls that came in pieces, now whole.
    mutating func finish() -> [ChatEvent] {
        defer { parts = [:] }
        return parts.sorted { $0.key < $1.key }.filter { !$0.value.name.isEmpty }.map { _, part in
            .call(ToolCall(id: part.id.isEmpty ? UUID().uuidString : part.id, name: part.name, arguments: part.arguments))
        }
    }
}
