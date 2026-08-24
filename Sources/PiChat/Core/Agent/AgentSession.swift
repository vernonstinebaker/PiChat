import Foundation

@MainActor
@Observable
public final class AgentSession {
    public let id: UUID
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date
    public var selectedModel: String = ""
    public var selectedProviderID: String = ""
    public var temperature: Double = 0.7
    public var maxTokens: Int = 8192
    public var systemPrompt: String = "You are a helpful assistant."
    /// Context limit reported by the server in a context-length rejection.
    /// Overrides the catalog-resolved window, which can advertise model
    /// capability instead of the configured KV-cache size.
    public var learnedContextWindow: Int?
    public var messages: [ChatMessage] = []
    /// Compacted request-context snapshot. Nil means the context equals the
    /// full transcript. The transcript is the user's record and is never
    /// compacted; only the model-facing context is.
    public var contextMessages: [ChatMessage]?
    public var maxMessages: Int = 1000

    public init(id: UUID = UUID(), title: String = "New Session") {
        self.id = id
        self.title = title
        createdAt = Date()
        updatedAt = Date()
    }

    public func appendUserMessage(_ content: String) {
        messages.append(ChatMessage(role: "user", content: content))
        trimMessagesIfNeeded()
        updatedAt = Date()
    }

    public func appendAssistantMessage(_ content: String) {
        messages.append(ChatMessage(role: "assistant", content: content))
        trimMessagesIfNeeded()
        updatedAt = Date()
    }

    private func trimMessagesIfNeeded() {
        guard messages.count > maxMessages else { return }
        let preserveCount = min(10, maxMessages / 2)
        let toRemove = messages.count - maxMessages + preserveCount
        if toRemove > 0 {
            messages.removeFirst(toRemove)
        }
    }
}
