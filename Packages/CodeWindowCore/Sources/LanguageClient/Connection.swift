import Foundation
import Synchronization

public enum ServerError: Error, Equatable {
    /// The server ended, or never started.
    case closed
    case refused(code: Int, message: String)
}

/// Talks to a language server through its standard input and output.
///
/// Sending never waits, and messages leave in the order they're sent. That
/// matters: a question about a file has to come after the edits before it.
final class Connection: Sendable {
    private struct State {
        var nextID = 1
        var waiting: [Int: CheckedContinuation<Data, any Error>] = [:]
        var isClosed = false
    }

    private let state = Mutex(State())
    private let writing = DispatchQueue(label: "LanguageServer.write", qos: .userInitiated)
    private let input: FileHandle
    private let process: ServerProcess
    /// A message without an answer: its name and the whole message.
    private let onNotification: @Sendable (String, Data) -> Void
    /// A question from the server, and its answer.
    private let onRequest: @Sendable (String, Data) -> JSONValue
    private let onClose: @Sendable () -> Void

    init(
        executable: URL, arguments: [String], environment: [String: String], folder: URL,
        onNotification: @escaping @Sendable (String, Data) -> Void,
        onRequest: @escaping @Sendable (String, Data) -> JSONValue,
        onClose: @escaping @Sendable () -> Void
    ) throws {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = folder
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        self.process = ServerProcess(process)
        self.input = input.fileHandleForWriting
        self.onNotification = onNotification
        self.onRequest = onRequest
        self.onClose = onClose
        // A server that has just ended mustn't end the app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()

        let reader = output.fileHandleForReading
        let thread = Thread { [weak self] in Self.read(reader) { self?.receive($0) ?? () }; self?.close() }
        thread.name = "LanguageServer.read"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    deinit { process.stop() }

    // MARK: Sending

    private struct Message<Params: Encodable>: Encodable {
        let jsonrpc = "2.0"
        var id: MessageID?
        var method: String
        var params: Params
    }

    private struct Answer: Encodable {
        let jsonrpc = "2.0"
        let id: MessageID
        let result: JSONValue
    }

    func notify(_ method: String, _ params: some Encodable) {
        send(Message(id: nil, method: method, params: params))
    }

    /// Asks something and waits for the answer. Cancelling the task tells the
    /// server to stop working on it.
    func request<Result: Decodable & Sendable>(_ method: String, _ params: some Encodable, as type: Result.Type) async throws -> Result {
        let id = state.withLock { state in
            defer { state.nextID += 1 }
            return state.nextID
        }
        let data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let isOpen = state.withLock { state in
                    if state.isClosed || Task.isCancelled { return false }
                    state.waiting[id] = continuation
                    return true
                }
                guard isOpen else {
                    continuation.resume(throwing: Task.isCancelled ? CancellationError() : ServerError.closed)
                    return
                }
                send(Message(id: .number(id), method: method, params: params))
            }
        } onCancel: {
            guard let continuation = state.withLock({ $0.waiting.removeValue(forKey: id) }) else { return }
            notify("$/cancelRequest", ["id": id])
            continuation.resume(throwing: CancellationError())
        }
        return try await Self.decode(data)
    }

    private struct Reply<Result: Decodable>: Decodable {
        struct Failure: Decodable { let code: Int; let message: String }
        let result: Result?
        let error: Failure?
    }

    /// Away from the caller, because a list of completions can be a megabyte.
    @concurrent
    private static func decode<Result: Decodable & Sendable>(_ data: Data) async throws -> Result {
        let reply = try JSONDecoder().decode(Reply<Result>.self, from: data)
        if let error = reply.error { throw ServerError.refused(code: error.code, message: error.message) }
        if let result = reply.result { return result }
        // "null" is a valid answer for anything optional.
        return try JSONDecoder().decode(Result.self, from: Data("null".utf8))
    }

    private func send(_ message: some Encodable) {
        guard let body = try? JSONEncoder().encode(message) else { return }
        let data = Data("Content-Length: \(body.count)\r\n\r\n".utf8) + body
        writing.async { [input] in try? input.write(contentsOf: data) }
    }

    // MARK: Receiving

    private struct Envelope: Decodable {
        let id: MessageID?
        let method: String?
    }

    private func receive(_ data: Data) {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else { return }
        if let method = envelope.method {
            if let id = envelope.id { send(Answer(id: id, result: onRequest(method, data))) } else { onNotification(method, data) }
        } else if case .number(let id) = envelope.id {
            state.withLock { $0.waiting.removeValue(forKey: id) }?.resume(returning: data)
        }
    }

    /// Cuts the stream into messages: a header with the length, then the body.
    private static func read(_ handle: FileHandle, _ receive: (Data) -> Void) {
        var buffer = Data()
        let separator = Data("\r\n\r\n".utf8)
        // Each turn has its own pool: this thread lives as long as the server,
        // and without one everything it ever read would stay in memory.
        while autoreleasepool(invoking: {
            let chunk = handle.availableData
            if chunk.isEmpty { return false }
            buffer += chunk
            while let header = buffer.range(of: separator) {
                let text = String(decoding: buffer[buffer.startIndex..<header.lowerBound], as: UTF8.self)
                let length = text.components(separatedBy: "\r\n")
                    .first { $0.lowercased().hasPrefix("content-length:") }
                    .flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) }
                guard let length else { buffer.removeSubrange(..<header.upperBound); continue }
                guard buffer.endIndex - header.upperBound >= length else { break }
                receive(Data(buffer[header.upperBound..<header.upperBound + length]))
                buffer = Data(buffer[(header.upperBound + length)...])
            }
            return true
        }) {}
    }

    // MARK: Ending

    func close() {
        let waiting: [CheckedContinuation<Data, any Error>]? = state.withLock { state in
            if state.isClosed { return nil }
            state.isClosed = true
            defer { state.waiting = [:] }
            return Array(state.waiting.values)
        }
        guard let waiting else { return }
        for continuation in waiting { continuation.resume(throwing: ServerError.closed) }
        process.stop()
        onClose()
    }

    var processID: Int32 { process.id }
}

/// Servers may number their own questions with text.
enum MessageID: Codable {
    case number(Int)
    case text(String)

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Int.self) { self = .number(number) } else { self = .text(try container.decode(String.self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .number(let number): try container.encode(number)
        case .text(let text): try container.encode(text)
        }
    }
}

/// `Process` isn't marked as safe to share. It's only started once and then
/// asked to stop, which it allows from anywhere.
private final class ServerProcess: @unchecked Sendable {
    private let process: Process
    init(_ process: Process) { self.process = process }
    var id: Int32 { process.processIdentifier }
    func stop() { if process.isRunning { process.terminate() } }
}
