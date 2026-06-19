import Foundation

public enum SessionStore {
    public nonisolated(unsafe) static var directoryOverride: URL?

    public static func save(_ data: SessionData) {
        guard let json = try? JSONEncoder().encode(data) else { return }
        let url = sessionDir().appendingPathComponent("\(data.id).json")
        try? json.write(to: url)
    }

    public static func saveSync(_ data: SessionData) throws {
        let json = try JSONEncoder().encode(data)
        let url = sessionDir().appendingPathComponent("\(data.id).json")
        try json.write(to: url, options: .atomic)
    }

    public static func load(_ id: UUID) -> SessionData? {
        let url = Self.sessionDir().appendingPathComponent("\(id.uuidString).json")
        guard
            let data = try? Data(contentsOf: url),
            let session = try? JSONDecoder().decode(SessionData.self, from: data) else { return nil }
        return session
    }

    public static func delete(_ id: UUID) {
        let url = Self.sessionDir().appendingPathComponent("\(id.uuidString).json")
        try? FileManager.default.removeItem(at: url)
    }

    public static func listSessions() -> [SessionManifest] {
        let dir = Self.sessionDir()
        guard
            let files = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey]
            ) else { return [] }

        return files.compactMap { url in
            guard url.pathExtension == "json" else { return nil }
            let idString = url.deletingPathExtension().lastPathComponent
            guard let id = UUID(uuidString: idString) else { return nil }
            let attrs = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            return SessionManifest(
                id: id,
                fileURL: url,
                modifiedAt: attrs?.contentModificationDate ?? Date()
            )
        }.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    public static func sessionDir() -> URL {
        if let override = directoryOverride {
            try? FileManager.default.createDirectory(at: override, withIntermediateDirectories: true)
            return override
        }
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("PiChat/Sessions")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

public struct SessionManifest: Identifiable, Sendable {
    public let id: UUID
    public let fileURL: URL
    public let modifiedAt: Date

    public func load() -> SessionData? {
        SessionStore.load(id)
    }
}

public struct SessionData: Codable, Sendable {
    public var id: String
    public var title: String
    public var createdAt: Double
    public var updatedAt: Double
    public var messages: [MessageData]
    public var selectedModel: String
    public var selectedProviderID: String
    public var thinkingEnabled: Bool
    public var temperature: Double
    public var maxTokens: Int

    public init(
        id: String,
        title: String,
        createdAt: Double,
        updatedAt: Double,
        messages: [MessageData],
        selectedModel: String,
        selectedProviderID: String = "",
        thinkingEnabled: Bool,
        temperature: Double,
        maxTokens: Int
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
        self.selectedModel = selectedModel
        self.selectedProviderID = selectedProviderID
        self.thinkingEnabled = thinkingEnabled
        self.temperature = temperature
        self.maxTokens = maxTokens
    }
}

public struct MessageData: Codable, Sendable {
    public var id: UUID?
    public var role: String
    public var content: String
    public var reasoningContent: String?
    public var toolCalls: [ToolCallData]?
    public var toolCallId: String?
    public var toolName: String?
    public var images: [ImageAttachment]?

    public init(from message: ChatMessage) {
        id = message.id
        role = message.role
        content = message.content
        reasoningContent = message.reasoningContent
        let validToolCalls = message.toolCalls?.filter(\.isValidForPersistence) ?? []
        toolCalls = validToolCalls.isEmpty ? nil : validToolCalls.map(ToolCallData.init)
        toolCallId = message.toolCallId
        toolName = message.toolName
        images = message.images
    }

    public func toChatMessage() -> ChatMessage {
        ChatMessage(
            id: id ?? UUID(),
            role: role,
            content: content,
            reasoningContent: reasoningContent,
            toolCalls: toolCalls?.compactMap(\.validToolCall),
            toolCallId: toolCallId,
            toolName: toolName,
            images: images
        )
    }
}

public struct ToolCallData: Codable, Sendable {
    public var id: String
    public var name: String
    public var argumentsJSON: String

    public init(from toolCall: ToolCall) {
        id = toolCall.id
        name = toolCall.name
        argumentsJSON = toolCall.argumentsJSON
    }

    public var toToolCall: ToolCall {
        ToolCall(id: id, name: name, argumentsJSON: argumentsJSON)
    }

    public var validToolCall: ToolCall? {
        guard isValidForPersistence else { return nil }
        return toToolCall
    }

    private var isValidForPersistence: Bool {
        !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

private extension ToolCall {
    var isValidForPersistence: Bool {
        !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public extension AgentSession {
    func snapshot() -> SessionData {
        SessionData(
            id: id.uuidString,
            title: title,
            createdAt: createdAt.timeIntervalSince1970,
            updatedAt: updatedAt.timeIntervalSince1970,
            messages: messages.map(MessageData.init),
            selectedModel: selectedModel,
            selectedProviderID: selectedProviderID,
            thinkingEnabled: false,
            temperature: temperature,
            maxTokens: maxTokens
        )
    }

    func restore(from data: SessionData) {
        createdAt = Date(timeIntervalSince1970: data.createdAt)
        updatedAt = Date(timeIntervalSince1970: data.updatedAt)
        selectedModel = data.selectedModel
        selectedProviderID = data.selectedProviderID
        // data.thinkingEnabled is kept in SessionData for Codable backward-compat but ignored at runtime
        temperature = data.temperature
        maxTokens = data.maxTokens
        for msg in data.messages {
            messages.append(msg.toChatMessage())
        }
    }
}
