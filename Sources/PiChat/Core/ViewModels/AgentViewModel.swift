import Foundation
import Observation

@MainActor
@Observable
public final class AgentViewModel {
    public private(set) var messages: [Message] = []
    /// Compacted model-facing context, tracked separately from the visible
    /// transcript. Compaction rewrites this (and persistence seeds the agent
    /// from it) while `messages` keeps the user's full history.
    public private(set) var contextSnapshot: [Message] = []
    public private(set) var isStreaming = false
    public private(set) var currentReasoning = ""
    public private(set) var currentResponse = ""
    public private(set) var currentToolName: String?
    public private(set) var lastError: String?
    public private(set) var streamingMessageID: UUID?
    public var temperature: Double
    public var maxTokens: Int
    public var systemPrompt: String
    public var compactionEnabled = AppSettings.contextCompactionEnabled
    public var projectPath: String?
    public var providerProfileID: String
    public var modelID: String {
        agent.provider.modelID
    }

    public var providerName: String {
        agent.provider.name
    }

    public var isThinkingModel: Bool {
        ModelFormatConfig.detect(for: modelID).supportsReasoningContent
    }

    public var contextWindow: Int {
        resolveContextWindow?(modelID) ?? 32768
    }

    public var resolveContextWindow: ((String) -> Int)?

    /// Context limit the server itself reported in a rejection. Takes
    /// precedence over the catalog-resolved window for this session+model.
    public private(set) var learnedContextWindow: Int?

    public var effectiveContextWindow: Int {
        min(contextWindow, learnedContextWindow ?? Int.max)
    }

    /// User compaction setting capped by the model's scaffolding ceiling.
    nonisolated static func effectiveCompactionThreshold(user: Double, scaffolding: ModelScaffolding) -> Double {
        min(user, scaffolding.compactionCeiling)
    }

    /// Estimated tokens in the agent's request context for the CURRENT
    /// sitting: zero when a session is opened, grows as messages are sent,
    /// and drops when auto-compaction or `/compress` folds history.
    public private(set) var contextTokensUsed = 0
    public private(set) var lastUsage: ChatUsage?
    public private(set) var sessionPromptTokens = 0
    public private(set) var sessionCachedTokens = 0
    public private(set) var lastToolSchemaCount = 0
    public private(set) var lastRunOutcome: RunOutcome?
    public private(set) var wastedPromptTokens = 0
    public private(set) var recentLoopObservations: [ToolLoopObservation] = []

    /// Estimated tokens of the COMPLETE session transcript — the full
    /// context including everything compaction has folded away. Never
    /// shrinks; survives restarts because the transcript does.
    public var sessionTokensTotal: Int {
        messages.reduce(0) { $0 + estimateTokens($1.contentText) }
    }

    private let agent: Agent
    private var abortSignal = AbortSignal()
    private var streamTask: Task<Void, Never>?
    private var lifecycleTask: Task<Void, Never>?
    private var currentRunID = UUID()

    public var onStreamingComplete: ((AgentViewModel) -> Void)?
    public var onIntermediateSave: ((AgentViewModel) -> Void)?
    public private(set) var sessionID = UUID()
    private var toolCallCountSinceLastSave = 0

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

    public func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed.lowercased() == "/compress" {
            compressNow()
            return
        }
        if isStreaming, !abortSignal.isAborted {
            return
        }
        isStreaming = true
        lastError = nil
        currentReasoning = ""
        currentResponse = ""
        currentToolName = nil
        abortSignal = AbortSignal()
        let runID = UUID()
        currentRunID = runID
        let previousRun = streamTask

        agentLog.debug("AgentViewModel.send starting new run")
        streamTask = Task { [weak self] in
            guard let self else { return }
            await previousRun?.value
            await lifecycleTask?.value
            await agent.waitUntilIdle()
            // Build the fully-rendered system prompt at send time so that
            // viewModel.systemPrompt stays as the user-editable base string.
            let scaffolding = ModelScaffolding.detect(for: agent.provider.modelID)
            let format = ModelFormatConfig.detect(for: agent.provider.modelID)
            var base = systemPrompt.isEmpty ? "You are a helpful assistant." : systemPrompt
            if !format.supportsReasoningContent {
                base += "\n<think>brief reasoning</think>\nyour final answer"
            }
            let rendered = ProjectContext.buildSystemPrompt(
                base: base,
                projectPath: projectPath,
                guidance: scaffolding.promptAddendum
            )
            let effectiveThreshold = Self.effectiveCompactionThreshold(
                user: AppSettings.contextCompactionThreshold,
                scaffolding: scaffolding
            )
            let currentConfig = await agent.config.overlaying(
                systemPrompt: rendered,
                temperature: temperature,
                maxTokens: maxTokens,
                contextWindow: effectiveContextWindow,
                compactionEnabled: compactionEnabled,
                compactionTriggerFraction: effectiveThreshold,
                meterEnabled: AppSettings.contextMeterEnabled,
                meterDetail: scaffolding.meterDetail
            )
            await agent.applyConfig(currentConfig)
            do {
                for try await event in agent.run(input: trimmed, abort: abortSignal) {
                    if Task.isCancelled {
                        agentLog.debug("AgentViewModel stream task cancelled mid-stream")
                        break
                    }
                    handleEvent(event)
                }
            } catch {
                agentLog.error("AgentViewModel stream error: \(error.localizedDescription)")
                lastError = error.localizedDescription
            }
            agentLog.debug("AgentViewModel stream task finishing, isStreaming -> false")
            if currentRunID == runID {
                isStreaming = false
                onStreamingComplete?(self)
            }
        }
    }

    public func stop() {
        agentLog.debug("AgentViewModel.stop called – abortSignal.abort + streamTask.cancel")
        abortSignal.abort()
        streamTask?.cancel()
        streamingMessageID = nil
    }

    public func dismissError() {
        lastError = nil
    }

    /// Re-estimates the agent's request-context size. Same estimator and
    /// calibration the compactor uses, so the badge and the trigger agree.
    private func refreshContextTokensUsed() {
        Task { [weak self] in
            guard let self else { return }
            let messages = await agent.messages
            let calibration = await agent.tokenCalibration
            let raw = messages.reduce(0) { $0 + $1.estimatedTokens }
            contextTokensUsed = Int((Double(raw) * calibration).rounded(.up))
        }
    }

    /// Handles the user-initiated `/compress` command: forces compaction of
    /// the agent history and appends a UI-only status note.
    private func compressNow() {
        guard !isStreaming else { return }
        isStreaming = true
        lastError = nil
        currentToolName = nil
        let runID = UUID()
        currentRunID = runID
        let previousRun = streamTask
        streamTask = Task { [weak self] in
            guard let self else { return }
            await previousRun?.value
            await lifecycleTask?.value
            await agent.waitUntilIdle()
            let beforeCount = await agent.messages.count
            let didCompact = await agent.compactNow()
            guard currentRunID == runID else { return }
            isStreaming = false
            if didCompact {
                contextSnapshot = await agent.messages
            }
            refreshContextTokensUsed()
            let note = didCompact
                ? "Compacted \(beforeCount) messages into a summary; recent context preserved."
                : "Nothing to compact — not enough conversation history yet."
            messages.append(Message(role: .assistant, content: [.text(TextContent(text: note))]))
        }
    }

    public func clear() {
        stop()
        messages.removeAll()
        currentReasoning = ""
        currentResponse = ""
        currentToolName = nil
        lastError = nil
        streamingMessageID = nil
        contextTokensUsed = 0
        lastUsage = nil
        sessionPromptTokens = 0
        sessionCachedTokens = 0
        lastToolSchemaCount = 0
        lastRunOutcome = nil
        wastedPromptTokens = 0
        recentLoopObservations = []
        learnedContextWindow = nil
        contextSnapshot = []
        enqueueReset(messages: [])
    }

    public func restoreSession(
        id: UUID,
        messages: [Message],
        context: [Message]? = nil,
        learnedContextWindow: Int? = nil
    ) {
        stop()
        sessionID = id
        self.messages = messages
        contextSnapshot = context ?? messages
        currentReasoning = ""
        currentResponse = ""
        currentToolName = nil
        lastError = nil
        streamingMessageID = nil
        // Nothing has been sent this sitting yet.
        contextTokensUsed = 0
        lastUsage = nil
        sessionPromptTokens = 0
        sessionCachedTokens = 0
        lastToolSchemaCount = 0
        lastRunOutcome = nil
        wastedPromptTokens = 0
        recentLoopObservations = []
        self.learnedContextWindow = learnedContextWindow
        enqueueReset(messages: context ?? messages)
    }

    private func enqueueReset(messages: [Message]) {
        let previous = streamTask
        lifecycleTask = Task {
            await previous?.value
            await agent.waitUntilIdle()
            _ = await agent.reset(messages: messages)
        }
    }

    func handleEvent(_ event: AgentEvent) {
        switch event {
        case let .messageStart(msg):
            messages.append(msg)
            contextSnapshot.append(msg)
            if msg.role == .assistant {
                streamingMessageID = msg.id
            }
            updateStreamingState(from: msg)
            refreshContextTokensUsed()
        case let .messageUpdate(msg):
            for (idx, existing) in messages.enumerated() where existing.id == msg.id {
                messages[idx] = msg
                updateStreamingState(from: msg)
                break
            }
        case let .messageEnd(msg):
            for (idx, existing) in messages.enumerated() where existing.id == msg.id {
                messages[idx] = msg
                updateStreamingState(from: msg)
                break
            }
            if let snapIdx = contextSnapshot.firstIndex(where: { $0.id == msg.id }) {
                contextSnapshot[snapIdx] = msg
            }
            if msg.role == .assistant {
                streamingMessageID = nil
                currentReasoning = ""
                currentResponse = ""
            }
            refreshContextTokensUsed()
        case let .toolExecutionStart(_, name):
            currentToolName = name
        case let .toolExecutionEnd(_, name, _):
            currentToolName = nil
            toolCallCountSinceLastSave += 1
            let isCriticalTool = ["write", "edit", "shell"].contains(name)
            if isCriticalTool || toolCallCountSinceLastSave >= 5 {
                toolCallCountSinceLastSave = 0
                onIntermediateSave?(self)
            }
        case let .error(err):
            lastError = err
        case let .messagesReplaced(replaced):
            // Compaction folded history into a summary. The transcript stays
            // intact as the user's record; only the model-facing context
            // snapshot adopts the compacted form.
            contextSnapshot = replaced
            refreshContextTokensUsed()
        case .agentStart:
            recentLoopObservations = []
        case .turnStart:
            // Fired after the per-turn compaction check, so the badge
            // reflects auto-compaction before the next request streams.
            refreshContextTokensUsed()
        case let .usageUpdate(usage):
            lastUsage = usage
            sessionPromptTokens += usage.promptTokens
            sessionCachedTokens += usage.cachedTokens
            lastToolSchemaCount = usage.toolSchemaCount
        case let .loopObservation(observation):
            recentLoopObservations.append(observation)
        case let .contextWindowLearned(limit):
            learnedContextWindow = limit
        case let .runEnd(outcome):
            lastRunOutcome = outcome
            switch outcome.kind {
            case .maxIterations, .loopBreaker, .error:
                wastedPromptTokens += outcome.promptTokens
            case .completed, .aborted:
                break
            }
        default:
            break
        }
    }

    private func updateStreamingState(from message: Message) {
        guard message.role == .assistant else { return }
        let newReasoning = message.content.compactMap { block in
            if case let .thinking(content) = block {
                return content.thinking
            }
            return nil
        }.joined(separator: "")
        let newResponse = message.content.compactMap { block in
            if case let .text(content) = block {
                return content.text
            }
            return nil
        }.joined(separator: "")

        currentReasoning = newReasoning
        currentResponse = newResponse
    }
}
