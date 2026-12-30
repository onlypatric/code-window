import Foundation

/// Keeps a conversation inside the model's window. Sizes are estimates,
/// corrected by what the model counted last time.
public struct ContextBudget: Sendable {
    public var limit: Int
    /// The model's count divided by the estimate.
    public var correction: Double

    public init(limit: Int, correction: Double = 1) {
        self.limit = limit
        self.correction = correction
    }

    static let removed = "[Left out to save room. Call the tool again if you need it.]"

    static func estimate(_ text: String) -> Int { text.utf8.count * 10 / 36 + 1 }

    static func estimate(_ message: ChatMessage) -> Int {
        4 + estimate(message.text) + message.toolCalls.reduce(0) { $0 + estimate($1.name) + estimate($1.arguments) + 8 }
    }

    public static func estimate(_ messages: [ChatMessage], tools: [ToolSpec]) -> Int {
        messages.reduce(0) { $0 + estimate($1) } + tools.reduce(0) { total, tool in
            total + estimate(tool.about) + tool.parameters.reduce(20) { $0 + estimate($1.about) + 8 }
        }
    }

    public func tokens(_ messages: [ChatMessage], tools: [ToolSpec]) -> Int {
        Int(Double(Self.estimate(messages, tools: tools)) * correction)
    }

    /// Room kept free for the reply.
    var reserve: Int { min(limit / 4, 4096) }

    /// The most one tool's answer may take, in bytes.
    public var largestResult: Int { max(2000, min(60_000, limit * 3 / 4)) }

    /// The messages to send, and how many were cut down or left out.
    public func fit(_ messages: [ChatMessage], tools: [ToolSpec]) -> (messages: [ChatMessage], left: Int) {
        var messages = messages, left = 0
        let room = limit - reserve
        func isOver() -> Bool { tokens(messages, tools: tools) > room }
        guard isOver() else { return (messages, 0) }

        // Old tool answers go first: they're big, and can be asked for again.
        let lastQuestion = messages.lastIndex { $0.role == .user } ?? 0
        for index in messages.indices where index < lastQuestion && messages[index].role == .tool && messages[index].text.utf8.count > 200 {
            messages[index].text = Self.removed
            left += 1
            if !isOver() { return (messages, left) }
        }
        // Then whole exchanges, oldest first, keeping the current one.
        while isOver(), let start = messages.firstIndex(where: { $0.role == .user }),
              let next = messages[(start + 1)...].firstIndex(where: { $0.role == .user }) {
            left += next - start
            messages.removeSubrange(start..<next)
        }
        // Then this exchange's own tool answers, but never the newest.
        let newest = messages.lastIndex { $0.role == .tool }
        for index in messages.indices where isOver() && messages[index].role == .tool && index != newest && messages[index].text != Self.removed {
            messages[index].text = Self.removed
            left += 1
        }
        return (messages, left)
    }
}
