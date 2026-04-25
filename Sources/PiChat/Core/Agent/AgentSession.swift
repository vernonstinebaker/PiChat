import Foundation

@MainActor
@Observable
public final class AgentSession {
    public let id: UUID
    public var title: String
    public var messages: [ChatMessage] = []
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), title: String = "New Session") {
        self.id = id
        self.title = title
        createdAt = Date()
        updatedAt = Date()
    }

    public func append(_ message: ChatMessage) {
        messages.append(message)
        updatedAt = Date()
    }

    public func appendUserMessage(_ content: String) {
        append(ChatMessage(role: "user", content: content))
    }

    public func appendAssistantMessage(_ content: String, toolCalls: [ToolCall]? = nil) {
        append(ChatMessage(role: "assistant", content: content, toolCalls: toolCalls))
    }

    public func appendToolResult(toolCallId: String, toolName: String, content: String) {
        append(ChatMessage(role: "tool", content: content, toolCallId: toolCallId, toolName: toolName))
    }
}
