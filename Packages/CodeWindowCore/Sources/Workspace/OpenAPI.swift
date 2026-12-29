import Foundation

/// An OpenAPI (or Swagger 2) schema, as far as browsing and trying it needs.
public struct OpenAPI: Equatable, Sendable {
    public struct Parameter: Equatable, Sendable, Identifiable {
        public enum Place: String, Sendable { case path, query, header, cookie }

        public var name: String
        public var place: Place
        public var isRequired: Bool
        /// The type as words, such as `integer`.
        public var type: String
        public var choices: [String]
        public var example: String

        public var id: String { place.rawValue + " " + name }
    }

    public struct Operation: Equatable, Sendable, Identifiable {
        /// In capitals.
        public var method: String
        public var path: String
        public var summary: String
        public var operationID: String
        public var tag: String
        public var parameters: [Parameter]
        /// What the body is sent as, or nil without one.
        public var contentType: String?
        /// A body to start from.
        public var body: String
        public var needsAuthorization: Bool

        public var id: String { method + " " + path }
    }

    public var title: String
    public var version: String
    /// The first server's address, which may be relative.
    public var server: String
    public var operations: [Operation]

    public struct Failure: LocalizedError {
        let message: String
        public var errorDescription: String? { message }
    }

    /// Whether a file's text looks like a schema, without reading all of it.
    public static func isSchema(_ text: String) -> Bool {
        text.prefix(4000).contains(/(?m)^\s*\{?\s*["']?(openapi|swagger)["']?\s*:\s*["']?[23]/)
    }

    // MARK: Reading

    public init(json: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: json) as? [String: Any],
              root["openapi"] != nil || root["swagger"] != nil, let paths = root["paths"] as? [String: Any]
        else { throw Failure(message: "This isn’t an OpenAPI schema.") }
        let info = root["info"] as? [String: Any]
        title = info?["title"] as? String ?? ""
        version = info?["version"].map { "\($0)" } ?? ""
        if let servers = root["servers"] as? [[String: Any]], var url = servers.first?["url"] as? String {
            for (name, value) in servers.first?["variables"] as? [String: [String: Any]] ?? [:] {
                url = url.replacingOccurrences(of: "{\(name)}", with: "\(value["default"] ?? "")")
            }
            server = url
        } else if let host = root["host"] as? String {
            server = ((root["schemes"] as? [String])?.first ?? "http") + "://" + host + (root["basePath"] as? String ?? "")
        } else {
            server = root["basePath"] as? String ?? ""
        }

        var operations: [Operation] = []
        let security = root["security"] as? [Any] ?? []
        for path in paths.keys.sorted() {
            guard let item = Self.resolve(paths[path], in: root) else { continue }
            for method in ["get", "post", "put", "patch", "delete", "head", "options"] {
                guard let operation = item[method] as? [String: Any] else { continue }
                // Those of the operation replace those of the path.
                var parameters: [Parameter] = [], body = "", contentType: String?
                for raw in (operation["parameters"] as? [Any] ?? []) + (item["parameters"] as? [Any] ?? []) {
                    guard let value = Self.resolve(raw, in: root), let name = value["name"] as? String,
                          let place = value["in"] as? String else { continue }
                    if place == "body" {
                        contentType = "application/json"
                        body = Self.pretty(Self.sample(value["schema"], in: root))
                        continue
                    }
                    guard let place = Parameter.Place(rawValue: place),
                          !parameters.contains(where: { $0.name == name && $0.place == place }) else { continue }
                    let schema = Self.resolve(value["schema"], in: root) ?? value
                    let example = value["example"] ?? schema["example"] ?? schema["default"]
                    parameters.append(Parameter(
                        name: name, place: place, isRequired: value["required"] as? Bool ?? false,
                        type: Self.type(of: schema), choices: (schema["enum"] as? [Any])?.map(Self.text) ?? [],
                        example: example.map(Self.text) ?? ""))
                }
                if let request = Self.resolve(operation["requestBody"], in: root), let content = request["content"] as? [String: Any] {
                    contentType = content["application/json"] != nil ? "application/json" : content.keys.sorted().first
                    if let contentType, let media = content[contentType] as? [String: Any] {
                        let example = media["example"]
                            ?? (media["examples"] as? [String: Any])?.values.lazy.compactMap { Self.resolve($0, in: root)?["value"] }.first
                        let value = example ?? Self.sample(media["schema"], in: root)
                        if contentType == "application/x-www-form-urlencoded", let fields = value as? [String: Any] {
                            body = fields.keys.sorted().map { "\($0)=\(Self.text(fields[$0]!))" }.joined(separator: "&")
                        } else {
                            body = Self.pretty(value)
                        }
                    }
                }
                operations.append(Operation(
                    method: method.uppercased(), path: path,
                    summary: operation["summary"] as? String ?? "", operationID: operation["operationId"] as? String ?? "",
                    tag: (operation["tags"] as? [String])?.first ?? "", parameters: parameters,
                    contentType: contentType, body: body,
                    needsAuthorization: !((operation["security"] as? [Any]) ?? security).isEmpty))
            }
        }
        self.operations = operations
    }

    /// Follows `$ref`s within the file.
    private static func resolve(_ value: Any?, in root: [String: Any], depth: Int = 0) -> [String: Any]? {
        guard let object = value as? [String: Any] else { return nil }
        guard let reference = object["$ref"] as? String else { return object }
        guard depth < 8, reference.hasPrefix("#/") else { return nil }
        var found: Any? = root
        for part in reference.dropFirst(2).split(separator: "/") {
            let key = part.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
            found = (found as? [String: Any])?[key]
        }
        return resolve(found, in: root, depth: depth + 1)
    }

    private static func type(of schema: [String: Any]) -> String {
        if let type = schema["type"] as? String {
            return type == "array" ? "array" : (schema["format"] as? String) ?? type
        }
        // `type: [string, "null"]`, and `anyOf` with null.
        if let types = schema["type"] as? [String] { return types.first { $0 != "null" } ?? "" }
        let options = (schema["anyOf"] ?? schema["oneOf"]) as? [[String: Any]]
        return options?.lazy.compactMap { $0["type"] as? String }.first { $0 != "null" } ?? ""
    }

    /// A value that fits a schema.
    private static func sample(_ raw: Any?, in root: [String: Any], depth: Int = 0) -> Any {
        guard depth < 6, let schema = resolve(raw, in: root) else { return NSNull() }
        if let value = schema["example"] ?? schema["default"] ?? (schema["enum"] as? [Any])?.first ?? schema["const"] { return value }
        if let parts = schema["allOf"] as? [Any] {
            return parts.reduce(into: [String: Any]()) { result, part in
                result.merge(sample(part, in: root, depth: depth + 1) as? [String: Any] ?? [:]) { $1 }
            }
        }
        if let options = (schema["anyOf"] ?? schema["oneOf"]) as? [[String: Any]] {
            return sample(options.first { $0["type"] as? String != "null" }, in: root, depth: depth + 1)
        }
        if let properties = schema["properties"] as? [String: Any] {
            return properties.reduce(into: [String: Any]()) { result, property in
                // The server's own fields aren't sent.
                if resolve(property.value, in: root)?["readOnly"] as? Bool != true {
                    result[property.key] = sample(property.value, in: root, depth: depth + 1)
                }
            }
        }
        switch type(of: schema) {
        case "object": return [String: Any]()
        case "array": return [sample(schema["items"], in: root, depth: depth + 1)]
        case "integer", "int32", "int64": return 0
        case "number", "float", "double": return 0
        case "boolean": return false
        case "email": return "user@example.com"
        case "date": return "2026-01-01"
        case "date-time": return "2026-01-01T00:00:00Z"
        case "uuid": return "00000000-0000-0000-0000-000000000000"
        default: return "string"
        }
    }

    private static func text(_ value: Any) -> String {
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
        if value is String || value is NSNumber { return "\(value)" }
        return pretty(value)
    }

    /// Indented JSON, or the text itself.
    public static func pretty(_ value: Any) -> String {
        if let text = value as? String { return text }
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
        else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Trying

    /// The request for an operation. Values are by parameter `id`; empty ones
    /// are left out.
    public static func request(
        _ operation: Operation, server: String, values: [String: String], body: String, authorization: String
    ) throws -> URLRequest {
        var path = operation.path
        var query: [URLQueryItem] = [], headers: [(String, String)] = [], cookies: [String] = []
        for parameter in operation.parameters {
            let value = values[parameter.id] ?? ""
            if value.isEmpty {
                if parameter.place == .path { throw Failure(message: "\(parameter.name) is needed.") }
                continue
            }
            switch parameter.place {
            case .path:
                let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
                path = path.replacingOccurrences(of: "{\(parameter.name)}", with: value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)
            case .query: query.append(URLQueryItem(name: parameter.name, value: value))
            case .header: headers.append((parameter.name, value))
            case .cookie: cookies.append("\(parameter.name)=\(value)")
            }
        }
        var base = server.trimmingCharacters(in: .whitespaces)
        if !base.contains("://") { base = "http://" + base }
        while base.hasSuffix("/") { base.removeLast() }
        guard var parts = URLComponents(string: base + path), parts.host?.isEmpty == false
        else { throw Failure(message: "The server’s address isn’t valid.") }
        if !query.isEmpty { parts.queryItems = (parts.queryItems ?? []) + query }
        guard let url = parts.url else { throw Failure(message: "The server’s address isn’t valid.") }

        var request = URLRequest(url: url)
        request.httpMethod = operation.method
        if !authorization.isEmpty {
            // A bare token is sent as a bearer token.
            request.setValue(authorization.contains(" ") ? authorization : "Bearer " + authorization, forHTTPHeaderField: "Authorization")
        }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if !cookies.isEmpty { request.setValue(cookies.joined(separator: "; "), forHTTPHeaderField: "Cookie") }
        if let type = operation.contentType, !body.isEmpty {
            request.setValue(type, forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(body.utf8)
        }
        return request
    }

    /// An endpoint named for an AI assistant, with the question left to write.
    public static func reference(_ operation: Operation, schema: String, line: Int?) -> String {
        let id = operation.operationID.isEmpty ? "" : " (operationId `\(operation.operationID)`)"
        return "Endpoint `\(operation.method) \(operation.path)`\(id) in the OpenAPI schema `\(schema)\(line.map { ":\($0)" } ?? "")`: "
    }

    /// The line a path is written on, counted from 1.
    public static func line(of operation: Operation, in text: String) -> Int? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let keys = ["\"\(operation.path)\":", "'\(operation.path)':", "\(operation.path):"]
        guard let start = lines.firstIndex(where: { line in
            let trimmed = line.drop { $0 == " " || $0 == "\t" || $0 == "{" }
            return keys.contains { trimmed.hasPrefix($0) }
        }) else { return nil }
        let method = operation.method.lowercased()
        let found = lines[(start + 1)...].prefix(2000).firstIndex { line in
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            return ["\"\(method)\":", "'\(method)':", "\(method):"].contains { trimmed.hasPrefix($0) }
        }
        return (found ?? start) + 1
    }
}
