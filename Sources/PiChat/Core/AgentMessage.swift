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
}
