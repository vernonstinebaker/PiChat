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

    private let agent: Agent
    private let persistence: SessionPersistence?
    private var abortSignal = AbortSignal()
    private var streamTask: Task<Void, Never>?

    private var sessionID = UUID()

    public init(
        agent: Agent,
        persistence: SessionPersistence? = nil
    ) {
        self.agent = agent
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

        let userMsg = Message(role: .user, content: [.text(TextContent(text: text))])
        messages.append(userMsg)

        streamTask = Task { [weak self] in
            guard let self else { return }
            do {
                for try await event in await agent.run(input: text, abort: abortSignal) {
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
                self?.isStreaming = false
                self?.saveToPersistence()
            }
        }
    }

    public func stop() {
        abortSignal.abort()
        streamTask?.cancel()
        streamTask = nil
        isStreaming = false
    }

    public func clear() {
        stop()
        messages.removeAll()
        currentReasoning = ""
        currentResponse = ""
        currentToolName = nil
        lastError = nil
    }

    private func handleEvent(_ event: AgentEvent) {
        switch event {
        case let .messageStart(msg):
            messages.append(msg)
        case let .messageUpdate(msg):
            for (idx, existing) in messages.enumerated() where existing.id == msg.id {
                messages[idx] = msg
                break
            }
        case let .messageEnd(msg):
            for (idx, existing) in messages.enumerated() where existing.id == msg.id {
                messages[idx] = msg
                break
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

extension Message {
    var contentText: String {
        content.compactMap { block in
            if case let .text(t) = block { return t.text }
            return nil
        }.joined(separator: "\n")
    }
}
