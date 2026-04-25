import Foundation

@MainActor
@Observable
public final class AgentSession {
    public let id: UUID
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date
    public var viewModel: ChatViewModel

    public init(
        id: UUID = UUID(),
        title: String = "New Session",
        defaultModel: String = "mlx-community/Qwen3.6-27B-8bit"
    ) {
        self.id = id
        self.title = title
        createdAt = Date()
        updatedAt = Date()
        viewModel = ChatViewModel()
        viewModel.selectedModel = defaultModel
    }

    public var messages: [ChatMessage] {
        viewModel.messages
    }

    public func appendUserMessage(_ content: String) {
        viewModel.messages.append(ChatMessage(role: "user", content: content))
        updatedAt = Date()
    }

    public func appendAssistantMessage(_ content: String) {
        viewModel.messages.append(ChatMessage(role: "assistant", content: content))
        updatedAt = Date()
    }
}
