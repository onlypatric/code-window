import Foundation
import Observation
import Workspace

/// A tab that reads a schema and tries its endpoints.
@Observable
final class APIModel: Identifiable {
    struct Response {
        var status: Int
        var headers: String
        var body: String
        var time: Duration
        var size: Int
    }

    let id = UUID()
    /// The schema's file, or a server's address for it.
    let source: String
    private(set) var api: OpenAPI?
    private(set) var failure: String?
    var filter = ""
    var selected: OpenAPI.Operation.ID? { didSet { if selected != oldValue { choose() } } }
    var server = ""
    /// Kept only for as long as the tab is open.
    var authorization = ""
    var values: [String: String] = [:]
    var body = ""
    private(set) var response: Response?
    private(set) var sendFailure: String?
    private(set) var isSending = false

    @ObservationIgnored private var text = ""
    @ObservationIgnored private var task: Task<Void, Never>?
    /// What was typed for each endpoint.
    @ObservationIgnored private var drafts: [OpenAPI.Operation.ID: ([String: String], String)] = [:]
    @ObservationIgnored private var current: OpenAPI.Operation.ID?

    init(source: String) {
        self.source = source
        let saved = UserDefaults.standard.dictionary(forKey: "api:" + source) as? [String: [String: String]] ?? [:]
        // Each is the parameters, and the body under a name no parameter has.
        drafts = saved.mapValues { values in (values.filter { $0.key != "" }, values[""] ?? "") }
    }

    private static let secretWords = ["password", "secret", "token", "authorization", "api_key", "apikey", "api-key", "cookie"]

    private static func isSecret(_ text: String) -> Bool {
        secretWords.contains { text.localizedCaseInsensitiveContains($0) }
    }

    /// Keeps what was typed for the next launch, leaving out anything that
    /// looks like a secret.
    private func keep() {
        if let current { drafts[current] = (values, body) }
        let saved = drafts.mapValues { values, body in
            var kept = values.filter { !Self.isSecret($0.key) }
            if !Self.isSecret(body) { kept[""] = body }
            return kept
        }
        UserDefaults.standard.set(saved, forKey: "api:" + source)
    }

    var isRemote: Bool { source.hasPrefix("http://") || source.hasPrefix("https://") }
    var name: String { api.map(\.title).flatMap { $0.isEmpty ? nil : $0 } ?? (source as NSString).lastPathComponent }

    var operation: OpenAPI.Operation? { api?.operations.first { $0.id == selected } }

    /// The endpoints that match the filter, under their tags.
    var groups: [(tag: String, operations: [OpenAPI.Operation])] {
        let found = (api?.operations ?? []).filter {
            filter.isEmpty || "\($0.method) \($0.path) \($0.summary) \($0.operationID)".localizedCaseInsensitiveContains(filter)
        }
        return Dictionary(grouping: found, by: \.tag).sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    func load(environment: [String: String]) async {
        do {
            let data: Data
            if isRemote, let url = URL(string: source) {
                data = try await URLSession.shared.data(from: url).0
            } else {
                data = try Data(contentsOf: URL(filePath: source))
            }
            text = String(decoding: data, as: UTF8.self)
            let json = text.drop(while: \.isWhitespace).hasPrefix("{") ? data : try await Self.convert(text, environment: environment)
            let new = try OpenAPI(json: json)
            if server.isEmpty || server == serverOfSchema(api) { server = serverOfSchema(new) }
            api = new
            failure = nil
            if operation == nil { selected = new.operations.first?.id }
        } catch {
            failure = error.localizedDescription
        }
    }

    /// A relative or missing address is filled in with the usual local one.
    private func serverOfSchema(_ api: OpenAPI?) -> String {
        guard let api else { return "" }
        if api.server.contains("://") { return api.server }
        let origin = isRemote ? URL(string: source).flatMap { url in
            url.host.map { "\(url.scheme ?? "http")://\($0)\(url.port.map { ":\($0)" } ?? "")" }
        } : nil
        return (origin ?? "http://localhost:8000") + api.server
    }

    /// YAML is read with the Ruby that comes with macOS, which needs nothing installed.
    private static func convert(_ text: String, environment: [String: String]) async throws -> Data {
        let script = "require 'yaml'; require 'json'; require 'date'; "
            + "print JSON.generate(YAML.safe_load(STDIN.read, permitted_classes: [Date, Time], aliases: true))"
        guard let output = await TextFilter.run(
            text, through: URL(filePath: "/usr/bin/ruby"), ["-e", script], in: .temporaryDirectory,
            environment: ["LANG": "en_US.UTF-8"])
        else { throw CocoaError(.fileReadCorruptFile) }
        return Data(output.utf8)
    }

    private func choose() {
        keep()
        current = selected
        task?.cancel()
        (response, sendFailure, isSending) = (nil, nil, false)
        if let selected, let draft = drafts[selected] {
            (values, body) = draft
        } else {
            values = Dictionary((operation?.parameters ?? []).map { ($0.id, $0.isRequired || $0.place == .path ? $0.example : "") }) { first, _ in first }
            body = operation?.body ?? ""
        }
    }

    func reference(to operation: OpenAPI.Operation, schema: String) -> String {
        OpenAPI.reference(operation, schema: schema, line: isRemote ? nil : OpenAPI.line(of: operation, in: text))
    }

    func send() {
        guard let operation else { return }
        keep()
        task?.cancel()
        sendFailure = nil
        response = nil
        let request: URLRequest
        do {
            request = try OpenAPI.request(operation, server: server, values: values, body: body, authorization: authorization)
        } catch {
            sendFailure = error.localizedDescription
            return
        }
        isSending = true
        task = Task {
            let start = ContinuousClock.now
            do {
                // Nothing is remembered between requests: no cookies, no cache.
                let (data, answer) = try await URLSession(configuration: .ephemeral).data(for: request)
                guard !Task.isCancelled else { return }
                guard let answer = answer as? HTTPURLResponse else { return isSending = false }
                let headers = answer.allHeaderFields.map { "\($0.key): \($0.value)" }.sorted().joined(separator: "\n")
                let shown = data.count > 2_000_000 ? "\(data.count) bytes, too large to show" :
                    (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)).map(OpenAPI.pretty)
                    ?? String(data: data, encoding: .utf8) ?? "\(data.count) bytes"
                response = Response(status: answer.statusCode, headers: headers, body: shown, time: .now - start, size: data.count)
            } catch {
                if !Task.isCancelled { sendFailure = error.localizedDescription }
            }
            // A newer request has a say of its own.
            if !Task.isCancelled { isSending = false }
        }
    }

    func close() {
        keep()
        task?.cancel()
    }

    func cancel() {
        task?.cancel()
        isSending = false
    }
}
