import Foundation
import Observation

@MainActor
@Observable
public final class AgentViewModel {
    public private(set) var messages: [Message] = []
    public private(set) var isStreaming = false
    public private(set) var currentReasoning = ""
    public private(set) var currentResponse = ""
    public private(set) var currentToolName: String?
    public private(set) var lastError: String?
    public private(set) var streamingMessageID: UUID?
    public var temperature: Double
    public var maxTokens: Int
    public var systemPrompt: String
    public var projectPath: String?
    public var providerProfileID: String
    public var modelID: String {
        agent.provider.modelID
    }

    public var isThinkingModel: Bool {
        ModelFormatConfig.detect(for: modelID).supportsReasoningContent
    }

    private let agent: Agent
    private let persistence: SessionPersistence?
    private var abortSignal = AbortSignal()
    private var streamTask: Task<Void, Never>?

    public var onStreamingComplete: ((AgentViewModel) -> Void)?
    public private(set) var sessionID = UUID()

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
        providerProfileID: String = "",
        persistence: SessionPersistence? = nil
    ) {
        self.agent = agent
        self.systemPrompt = systemPrompt
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.providerProfileID = providerProfileID
        self.persistence = persistence
    }

    public func send(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !isStreaming else { return }
        isStreaming = true
        lastError = nil
        currentReasoning = ""
        currentResponse = ""
        currentToolName = nil
        abortSignal = AbortSignal()

        streamTask = Task { [weak self] in
            guard let self else { return }
            // Build the fully-rendered system prompt at send time so that
            // viewModel.systemPrompt stays as the user-editable base string.
            let format = ModelFormatConfig.detect(for: agent.provider.modelID)
            var base = systemPrompt.isEmpty ? "You are a helpful assistant." : systemPrompt
            if !format.supportsReasoningContent {
                base += "\n<think>brief reasoning</think>\nyour final answer"
            }
            let rendered = ProjectContext.buildSystemPrompt(base: base, projectPath: projectPath)
            let currentConfig = AgentConfig(
                systemPrompt: rendered,
                temperature: temperature,
                maxTokens: maxTokens
            )
            await agent.applyConfig(currentConfig)
            do {
                for try await event in agent.run(input: text, abort: abortSignal) {
                    if Task.isCancelled { break }
                    await MainActor.run { [weak self] in
                        self?.handleEvent(event)
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.lastError = error.localizedDescription
                }
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                isStreaming = false
                saveToPersistence()
                onStreamingComplete?(self)
            }
        }
    }

    public func stop() {
        abortSignal.abort()
        streamTask?.cancel()
        streamTask = nil
        isStreaming = false
        streamingMessageID = nil
    }

    public func clear() {
        stop()
        messages.removeAll()
        currentReasoning = ""
        currentResponse = ""
        currentToolName = nil
        lastError = nil
        streamingMessageID = nil
    }

    public func restoreSession(id: UUID, messages: [Message]) {
        stop()
        sessionID = id
        self.messages = messages
        currentReasoning = ""
        currentResponse = ""
        currentToolName = nil
        lastError = nil
        streamingMessageID = nil
    }

    private func handleEvent(_ event: AgentEvent) {
        switch event {
        case let .messageStart(msg):
            messages.append(msg)
            if msg.role == .assistant {
                streamingMessageID = msg.id
            }
            updateStreamingState(from: msg)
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
            if msg.role == .assistant {
                streamingMessageID = nil
                currentReasoning = ""
                currentResponse = ""
            }
        case let .toolExecutionStart(_, name):
            currentToolName = name
        case .toolExecutionEnd:
            currentToolName = nil
        case let .error(err):
            lastError = err
        default:
            break
        }
    }

    private func updateStreamingState(from message: Message) {
        guard message.role == .assistant else { return }
        let newReasoning = message.content.compactMap { block in
            if case let .thinking(content) = block { return content.thinking }
            return nil
        }.joined(separator: "")
        let newResponse = message.content.compactMap { block in
            if case let .text(content) = block { return content.text }
            return nil
        }.joined(separator: "")

        currentReasoning = newReasoning
        currentResponse = newResponse
    }

    private func saveToPersistence() {
        guard let persistence else { return }
        let session = PersistedSession(
            id: sessionID,
            title: messages.first?.contentText ?? "Session",
            messages: messages,
            config: PersistedSessionConfig(
                model: agent.provider.modelID,
                provider: agent.provider.name
            )
        )
        Task {
            try? await persistence.writeSession(session)
        }
    }
}
