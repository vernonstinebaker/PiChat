import Foundation

public struct PersistedSessionConfig: Codable, Sendable, Equatable {
    public var model: String
    public var provider: String
    public var temperature: Double
    public var maxTokens: Int
    public var includeReasoning: Bool

    public init(
        model: String,
        provider: String,
        temperature: Double = 0.7,
        maxTokens: Int = 4096,
        includeReasoning: Bool = false
    ) {
        self.model = model
        self.provider = provider
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.includeReasoning = includeReasoning
    }
}

public struct PersistedSession: Codable, Sendable {
    public var id: UUID
    public var title: String
    public var messages: [Message]
    public var config: PersistedSessionConfig
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID,
        title: String,
        messages: [Message],
        config: PersistedSessionConfig,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.messages = messages
        self.config = config
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct PersistedSessionMetadata: Sendable, Identifiable, Equatable {
    public var id: UUID
    public var title: String
    public var messageCount: Int
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID,
        title: String,
        messageCount: Int,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.title = title
        self.messageCount = messageCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public protocol SessionPersistence: Sendable {
    func readSession(id: UUID) async throws -> PersistedSession?
    func writeSession(_ data: PersistedSession) async throws
    func deleteSession(id: UUID) async throws
    func listSessions() async throws -> [PersistedSessionMetadata]
}
