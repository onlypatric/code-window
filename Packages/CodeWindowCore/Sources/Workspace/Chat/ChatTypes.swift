import Foundation

/// One thing said in a conversation.
public struct ChatMessage: Sendable, Equatable, Codable {
    public enum Role: String, Sendable, Codable { case system, user, assistant, tool }

    public var role: Role
    public var text: String
    /// What a model that reasons first thought, when it says.
    public var thinking = ""
    public var toolCalls: [ToolCall] = []
    /// For a tool's answer, which call it answers.
    public var callID = ""
    public var toolName = ""

    public init(_ role: Role, _ text: String, toolCalls: [ToolCall] = [], callID: String = "", toolName: String = "") {
        self.role = role
        self.text = text
        self.toolCalls = toolCalls
        self.callID = callID
        self.toolName = toolName
    }
}

public struct ToolCall: Sendable, Equatable, Identifiable, Codable {
    public var id: String
    public var name: String
    /// A JSON object, as the model wrote it.
    public var arguments: String

    public init(id: String = UUID().uuidString, name: String, arguments: String) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }

    public var values: [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any] ?? [:]
    }
}

/// A tool as the model is told about it.
public struct ToolSpec: Sendable, Equatable {
    public struct Parameter: Sendable, Equatable {
        public let name: String
        /// A JSON schema type.
        public let type: String
        public let about: String
        public let isRequired: Bool
    }

    public let name: String
    public let about: String
    public let parameters: [Parameter]

    public init(_ name: String, _ about: String, _ parameters: [(String, String, String, Bool)] = []) {
        self.name = name
        self.about = about
        self.parameters = parameters.map { Parameter(name: $0.0, type: $0.1, about: $0.2, isRequired: $0.3) }
    }

    /// The shape both Ollama and OpenAI take.
    var json: [String: Any] {
        ["type": "function", "function": [
            "name": name, "description": about,
            "parameters": [
                "type": "object",
                "properties": Dictionary(uniqueKeysWithValues: parameters.map { ($0.name, ["type": $0.type, "description": $0.about]) }),
                "required": parameters.filter(\.isRequired).map(\.name),
            ],
        ] as [String: Any]]
    }
}

/// How much of the window the last exchange took, in the model's count.
public struct TokenUsage: Sendable, Equatable {
    public var prompt = 0
    public var reply = 0

    public init(prompt: Int = 0, reply: Int = 0) {
        self.prompt = prompt
        self.reply = reply
    }
}

/// A piece of a reply as it arrives.
public enum ChatEvent: Sendable, Equatable {
    case text(String)
    case thinking(String)
    case call(ToolCall)
    case usage(TokenUsage)
    /// The reply ran into the length limit.
    case cutOff
}

public struct ChatFailure: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Where replies come from.
public protocol ChatClient: Sendable {
    func reply(
        to messages: [ChatMessage], tools: [ToolSpec], model: String, contextLength: Int
    ) -> AsyncThrowingStream<ChatEvent, Error>
}
