import Foundation

public enum SessionStore {
    private static let stateLock = NSRecursiveLock()
    /// All access is serialized on stateLock.
    private nonisolated(unsafe) static var _directoryOverride: URL?

    /// Ambient session-directory override. Tests should prefer
    /// `withDirectoryOverride(_:body:)`, which pins the directory atomically
    /// across a whole I/O section so parallel test suites cannot interleave.
    public static var directoryOverride: URL? {
        get { stateLock.withLock { _directoryOverride } }
        set { stateLock.withLock { _directoryOverride = newValue } }
    }

    /// Runs `body` with `directoryOverride` pinned to `dir`, serializing all
    /// SessionStore I/O and override changes for the duration. Restores the
    /// previous override afterwards.
    public static func withDirectoryOverride<T>(_ dir: URL?, _ body: () throws -> T) rethrows -> T {
        try stateLock.withLock {
            let previous = _directoryOverride
            _directoryOverride = dir
            defer { _directoryOverride = previous }
            return try body()
        }
    }

    /// Resolves the directory for one operation: an explicit directory wins,
    /// then the ambient override, then the default Application Support path.
    /// App-flow tests inject a directory instead of touching the ambient
    /// override, so parallel suites can never leak sessions into the real
    /// store.
    private static func resolveDir(_ directory: URL?) -> URL {
        if let directory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory
        }
        return sessionDir()
    }

    public static func save(_ data: SessionData, directory: URL? = nil) {
        guard let json = try? JSONEncoder().encode(data) else { return }
        stateLock.withLock {
            let url = resolveDir(directory).appendingPathComponent("\(data.id).json")
            try? json.write(to: url)
        }
    }

    public static func saveSync(_ data: SessionData, directory: URL? = nil) throws {
        let json = try JSONEncoder().encode(data)
        try stateLock.withLock {
            let url = resolveDir(directory).appendingPathComponent("\(data.id).json")
            try json.write(to: url, options: .atomic)
        }
    }

    public static func load(_ id: UUID, directory: URL? = nil) -> SessionData? {
        stateLock.withLock {
            let url = resolveDir(directory).appendingPathComponent("\(id.uuidString).json")
            guard
                let data = try? Data(contentsOf: url),
                let session = try? JSONDecoder().decode(SessionData.self, from: data) else { return nil }
            return session
        }
    }

    public static func quarantineCorrupt(url: URL, directory: URL? = nil) {
        stateLock.withLock {
            let destDir = resolveDir(directory).appendingPathComponent("Corrupt")
            do {
                try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
                let dest = destDir.appendingPathComponent(url.lastPathComponent)
                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }
                try FileManager.default.moveItem(at: url, to: dest)
            } catch {
                agentLog.error("Failed to quarantine session \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
    }

    public static func delete(_ id: UUID, directory: URL? = nil) {
        stateLock.withLock {
            let url = resolveDir(directory).appendingPathComponent("\(id.uuidString).json")
            try? FileManager.default.removeItem(at: url)
        }
    }

    public static func listSessions(directory: URL? = nil) -> [SessionManifest] {
        stateLock.withLock {
            let dir = resolveDir(directory)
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
    }

    public static func sessionDir() -> URL {
        stateLock.withLock {
            if let override = _directoryOverride {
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
    public var contextMessages: [MessageData]?
    public var selectedModel: String
    public var selectedProviderID: String
    public var thinkingEnabled: Bool
    public var temperature: Double
    public var maxTokens: Int
    public var systemPrompt: String
    public var learnedContextWindow: Int?

    public init(
        id: String,
        title: String,
        createdAt: Double,
        updatedAt: Double,
        messages: [MessageData],
        contextMessages: [MessageData]? = nil,
        selectedModel: String,
        selectedProviderID: String = "",
        thinkingEnabled: Bool,
        temperature: Double,
        maxTokens: Int,
        systemPrompt: String = "You are a helpful assistant.",
        learnedContextWindow: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
        self.contextMessages = contextMessages
        self.selectedModel = selectedModel
        self.selectedProviderID = selectedProviderID
        self.thinkingEnabled = thinkingEnabled
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.systemPrompt = systemPrompt
        self.learnedContextWindow = learnedContextWindow
    }

    enum CodingKeys: String, CodingKey {
        case id, title, createdAt, updatedAt, messages, contextMessages, selectedModel
        case selectedProviderID, thinkingEnabled, temperature, maxTokens, systemPrompt
        case learnedContextWindow
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        createdAt = try container.decode(Double.self, forKey: .createdAt)
        updatedAt = try container.decode(Double.self, forKey: .updatedAt)
        messages = try container.decode([MessageData].self, forKey: .messages)
        contextMessages = try container.decodeIfPresent([MessageData].self, forKey: .contextMessages)
        selectedModel = try container.decode(String.self, forKey: .selectedModel)
        selectedProviderID = try container.decodeIfPresent(String.self, forKey: .selectedProviderID) ?? ""
        thinkingEnabled = try container.decodeIfPresent(Bool.self, forKey: .thinkingEnabled) ?? false
        temperature = try container.decodeIfPresent(Double.self, forKey: .temperature) ?? 0.7
        maxTokens = try container.decodeIfPresent(Int.self, forKey: .maxTokens) ?? 8192
        systemPrompt = try container.decodeIfPresent(String.self, forKey: .systemPrompt)
            ?? "You are a helpful assistant."
        learnedContextWindow = try container.decodeIfPresent(Int.self, forKey: .learnedContextWindow)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(messages, forKey: .messages)
        try container.encodeIfPresent(contextMessages, forKey: .contextMessages)
        try container.encode(selectedModel, forKey: .selectedModel)
        try container.encode(selectedProviderID, forKey: .selectedProviderID)
        try container.encode(thinkingEnabled, forKey: .thinkingEnabled)
        try container.encode(temperature, forKey: .temperature)
        try container.encode(maxTokens, forKey: .maxTokens)
        try container.encode(systemPrompt, forKey: .systemPrompt)
        try container.encodeIfPresent(learnedContextWindow, forKey: .learnedContextWindow)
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
            contextMessages: contextMessages?.map(MessageData.init),
            selectedModel: selectedModel,
            selectedProviderID: selectedProviderID,
            thinkingEnabled: false,
            temperature: temperature,
            maxTokens: maxTokens,
            systemPrompt: systemPrompt,
            learnedContextWindow: learnedContextWindow
        )
    }

    func restore(from data: SessionData) {
        createdAt = Date(timeIntervalSince1970: data.createdAt)
        updatedAt = Date(timeIntervalSince1970: data.updatedAt)
        selectedModel = data.selectedModel
        selectedProviderID = data.selectedProviderID
        temperature = data.temperature
        maxTokens = data.maxTokens
        systemPrompt = data.systemPrompt
        learnedContextWindow = data.learnedContextWindow
        messages = data.messages.map { $0.toChatMessage() }
        contextMessages = data.contextMessages?.map { $0.toChatMessage() }
    }
}
