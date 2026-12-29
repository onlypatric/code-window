import Foundation

/// Builds React components to look at on their own.
public enum ComponentPreview {
    public struct Prop: Decodable, Equatable, Sendable, Identifiable {
        public enum Kind: String, Decodable, Sendable { case string, number, boolean, choice, function, node, json }

        /// One of the values a choice can have.
        public enum Choice: Decodable, Equatable, Hashable, Sendable {
            case text(String), number(Double)

            public init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let text = try? container.decode(String.self) { self = .text(text) } else { self = .number(try container.decode(Double.self)) }
            }

            /// How it's written in JSON.
            public var json: String {
                switch self {
                case .text(let text): ComponentPreview.json(text)
                case .number(let number): number == number.rounded() ? String(Int(number)) : String(number)
                }
            }
        }

        public var name: String
        public var optional: Bool
        /// The type as TypeScript writes it.
        public var type: String
        public var kind: Kind
        public var choices: [Choice]?
        /// A starting value for a required prop, as JSON.
        public var value: String?

        public var id: String { name }
    }

    public struct Props: Decodable, Sendable {
        public var components: [String: [Prop]]
        public var note: String?
    }

    public struct Build: Decodable, Sendable {
        public struct Message: Decodable, Equatable, Sendable {
            public var text: String
            public var file: String?
            public var line: Int?

            public init(text: String, file: String? = nil, line: Int? = nil) {
                self.text = text
                self.file = file
                self.line = line
            }
        }

        public var errors: [Message]
        /// The project's files that went into it.
        public var inputs: [String]?
        /// The project's folder of files asked for by path.
        public var publicFolder: String?

        private enum CodingKeys: String, CodingKey { case errors, inputs, publicFolder = "public" }
    }

    public struct Request: Encodable, Sendable {
        public var project: String
        public var file: String
        public var out: String
        public var esbuild: String

        /// The export to show. Nil with a `local` name that isn't exported.
        public var export: String?
        public var local: String?
        /// Fills the panel and is wrapped in the app's layouts.
        public var page = false

        public init(project: String, file: String, out: String, esbuild: String) {
            self.project = project
            self.file = file
            self.out = out
            self.esbuild = esbuild
        }
    }

    public struct Failure: LocalizedError {
        let output: String
        public var errorDescription: String? { output }
    }

    public static var script: URL? { Bundle.module.url(forResource: "preview", withExtension: "mjs") }

    /// A string as JSON.
    public static func json(_ text: String) -> String {
        (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }

    /// An object from names and values that are already JSON. Values that
    /// aren't valid are left out.
    public static func object(_ values: [String: String]) -> String {
        let pairs = values.sorted { $0.key < $1.key }.compactMap { name, value in
            isValid(value) ? json(name) + ":" + value : nil
        }
        return "{" + pairs.joined(separator: ",") + "}"
    }

    public static func isValid(_ json: String) -> Bool {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)) != nil
    }

    public static func build(_ request: Request, environment: [String: String]) async throws -> Build {
        try await run("build", request, environment)
    }

    public static func props(_ request: Request, environment: [String: String]) async throws -> Props {
        try await run("props", request, environment)
    }

    /// What the project's Tailwind offers. Both are empty without it.
    public struct Tailwind: Decodable, Sendable {
        public var classes: [String]
        public var colors: [String: String]
    }

    public static func tailwind(project: String, file: String, environment: [String: String]) async throws -> Tailwind {
        try await run("classes", Request(project: project, file: file, out: "", esbuild: ""), environment)
    }

    @concurrent
    private static func run<Result: Decodable & Sendable>(
        _ command: String, _ request: Request, _ environment: [String: String]
    ) async throws -> Result {
        guard let script else { throw Failure(output: "The preview script is missing from the app.") }
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/env")
        let options = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        process.arguments = ["node", script.plainPath, command, options]
        process.environment = environment
        process.currentDirectoryURL = URL(filePath: request.project, directoryHint: .isDirectory)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = (try? output.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        // Tools may print warnings first; the answer is the last line.
        let text = String(decoding: data, as: UTF8.self)
        guard let line = text.split(separator: "\n").last(where: { $0.hasPrefix("{") }),
              let result = try? JSONDecoder().decode(Result.self, from: Data(line.utf8))
        else { throw Failure(output: text.isEmpty ? "Node didn’t answer." : String(text.suffix(2000))) }
        return result
    }
}
