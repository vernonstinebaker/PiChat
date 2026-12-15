import Foundation
import Observation

public struct StreamingSnapshot: Sendable, Equatable {
    public var messageID: UUID?
    public var reasoning: String = ""
    public var response: String = ""
    public var activeToolName: String?

    public init(
        messageID: UUID? = nil,
        reasoning: String = "",
        response: String = "",
        activeToolName: String? = nil
    ) {
        self.messageID = messageID
        self.reasoning = reasoning
        self.response = response
        self.activeToolName = activeToolName
    }
}

public enum RunPhase: Sendable, Equatable {
    case idle
    case streaming(StreamingSnapshot)
    case compacting
    case failed(String)
}

@MainActor
@Observable
public final class AgentViewModel {
    public internal(set) var messages: [Message] = []
    /// Compacted model-facing context, tracked separately from the visible
    /// transcript. Compaction rewrites this (and persistence seeds the agent
    /// from it) while `messages` keeps the user's full history.
    public internal(set) var contextSnapshot: [Message] = []
    public private(set) var runPhase: RunPhase = .idle
    public var temperature: Double
    public var maxTokens: Int
    public var systemPrompt: String
    public var compactionEnabled = AppSettings.contextCompactionEnabled
    public var projectPath: String?
    public var providerProfileID: String
    public var resolveContextWindow: ((String) -> Int)?
    /// Context limit the server itself reported in a rejection. Takes
    /// precedence over the catalog-resolved window for this session+model.
    public internal(set) var learnedContextWindow: Int?
    /// Estimated tokens in the agent's request context for the CURRENT
    /// sitting: zero when a session is opened, grows as messages are sent,
    /// and drops when auto-compaction or `/compress` folds history.
    public internal(set) var contextTokensUsed = 0
    public internal(set) var lastUsage: ChatUsage?
    public internal(set) var sessionPromptTokens = 0
    public internal(set) var sessionCachedTokens = 0
    public internal(set) var lastToolSchemaCount = 0
    public internal(set) var lastRunOutcome: RunOutcome?
    public internal(set) var wastedPromptTokens = 0
    public internal(set) var recentLoopObservations: [ToolLoopObservation] = []
    public var onStreamingComplete: ((AgentViewModel) -> Void)?
    public var onIntermediateSave: ((AgentViewModel) -> Void)?
    public internal(set) var sessionID = UUID()

    let agent: Agent
    var abortSignal = AbortSignal()
    var streamTask: Task<Void, Never>?
    var lifecycleTask: Task<Void, Never>?
    var currentRunID = UUID()
    var toolCallCountSinceLastSave = 0

    public var isStreaming: Bool {
        switch runPhase {
        case .streaming, .compacting:
            true
        case .idle, .failed:
            false
        }
    }

    public var currentReasoning: String {
        streamingSnapshot?.reasoning ?? ""
    }

    public var currentResponse: String {
        streamingSnapshot?.response ?? ""
    }

    public var currentToolName: String? {
        streamingSnapshot?.activeToolName
    }

    public var lastError: String? {
        if case let .failed(message) = runPhase {
            return message
        }
        return nil
    }

    public var streamingMessageID: UUID? {
        streamingSnapshot?.messageID
    }

    private var streamingSnapshot: StreamingSnapshot? {
        if case let .streaming(snapshot) = runPhase {
            return snapshot
        }
        return nil
    }

    public var modelID: String {
        agent.provider.modelID
    }

    public var providerName: String {
        agent.provider.name
    }

    public var contextWindow: Int {
        resolveContextWindow?(modelID) ?? 32768
    }

    public var effectiveContextWindow: Int {
        min(contextWindow, learnedContextWindow ?? Int.max)
    }

    public var sessionTokensTotal: Int {
        messages.reduce(0) { $0 + estimateTokens($1.contentText) }
    }

    public var liveThinking: String {
        liveStructuredDisplay.reasoning
    }

    public var liveResponse: String {
        liveStructuredDisplay.response
    }

    private var liveStructuredDisplay: (reasoning: String, response: String) {
        if currentReasoning.isEmpty, currentResponse.isEmpty {
            return ("", "")
        }
        if !currentReasoning.isEmpty, !currentResponse.isEmpty {
            return (currentReasoning, currentResponse)
        }
        if currentReasoning.isEmpty, !currentResponse.isEmpty {
            let extracted = ThinkingContentExtractor.extractStreaming(from: currentResponse)
            if extracted.hasThinking {
                return (extracted.thinking, extracted.mainContent)
            }
        }
        return (currentReasoning, currentResponse)
    }

    /// User compaction setting capped by the model's scaffolding ceiling.
    nonisolated static func effectiveCompactionThreshold(user: Double, scaffolding: ModelScaffolding) -> Double {
        min(user, scaffolding.compactionCeiling)
    }

    public init(
        agent: Agent,
        systemPrompt: String = "You are a helpful assistant.",
        temperature: Double = 0.7,
        maxTokens: Int = 8192,
        providerProfileID: String = ""
    ) {
        self.agent = agent
        self.systemPrompt = systemPrompt
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.providerProfileID = providerProfileID
    }

    func setRunPhase(_ phase: RunPhase) {
        runPhase = phase
    }

    func updateStreamingSnapshot(_ update: (inout StreamingSnapshot) -> Void) {
        guard case let .streaming(snapshot) = runPhase else { return }
        var updated = snapshot
        update(&updated)
        runPhase = .streaming(updated)
    }
}
