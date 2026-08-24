import Foundation

public enum MessageRole: String, Codable, Sendable, CaseIterable {
    case system
    case user
    case assistant
    case tool
}

public struct Message: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var role: MessageRole
    public var content: [MessageContent]
    public var toolCallID: String?
    public var toolName: String?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        role: MessageRole,
        content: [MessageContent],
        toolCallID: String? = nil,
        toolName: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.createdAt = createdAt
    }
}

public extension Message {
    var contentText: String {
        content.compactMap { block in
            if case let .text(t) = block {
                return t.text
            }
            return nil
        }.joined(separator: "\n")
    }

    /// Estimated request tokens for everything serialized to the provider —
    /// text, thinking, tool-call arguments, and images — not just visible
    /// text. The compaction trigger and the pre-flight clamp both use this;
    /// `contentText` alone misses tool-call payloads such as `write` bodies.
    var estimatedTokens: Int {
        content.reduce(0) { sum, block in
            switch block {
            case let .text(text):
                sum + estimateTokens(text.text)
            case let .thinking(thinking):
                sum + estimateTokens(thinking.thinking)
            case let .toolCall(call):
                sum + estimateTokens(encodeToolCallArguments(call.arguments)) + 8
            case .image:
                sum + 1100
            }
        }
    }
}
