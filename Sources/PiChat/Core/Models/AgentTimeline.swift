import Foundation

public struct AgentTimelineRun: Identifiable, Equatable {
    public let id: String
    public let prompt: Message?
    public let entries: [AgentTimelineEntry]

    public init(id: String, prompt: Message?, entries: [AgentTimelineEntry]) {
        self.id = id
        self.prompt = prompt
        self.entries = entries
    }
}

public enum AgentTimelineEntry: Identifiable, Equatable {
    case assistant(id: String, content: String, reasoning: String?)
    case toolCall(id: String, name: String, arguments: String)
    case toolResult(id: String, name: String, content: String)
    case runningTool(id: String, name: String)
    case pendingAssistant(id: String)
    case error(id: String, content: String)
    case loop(id: String, level: String, tool: String, count: Int)

    public var id: String {
        switch self {
        case let .assistant(id, _, _): id
        case let .toolCall(id, _, _): id
        case let .toolResult(id, _, _): id
        case let .runningTool(id, _): id
        case let .pendingAssistant(id): id
        case let .error(id, _): id
        case let .loop(id, _, _, _): id
        }
    }
}

public enum LiveMarkdownMode: Equatable, Sendable {
    case plain
    case markdown

    public static func mode(isLive: Bool) -> LiveMarkdownMode {
        isLive ? .plain : .markdown
    }
}

public enum ChatTranscriptLayout {
    public static func frozenMessages(
        _ messages: [Message],
        isStreaming: Bool,
        streamingID: UUID?
    ) -> [Message] {
        guard isStreaming, let streamingID else { return messages }
        return messages.filter { $0.id != streamingID }
    }

    public static func shouldRefreshFrozenRuns(
        previousCount: Int,
        count: Int,
        wasStreaming: Bool,
        isStreaming: Bool
    ) -> Bool {
        previousCount != count || wasStreaming != isStreaming
    }

    public static func frozenTimelineRuns(
        messages: [Message],
        isStreaming: Bool,
        streamingID: UUID?,
        loopObservations: [ToolLoopObservation] = []
    ) -> [AgentTimelineRun] {
        AgentTimelineBuilder.build(
            from: frozenMessages(messages, isStreaming: isStreaming, streamingID: streamingID),
            isStreaming: false,
            currentToolName: nil,
            lastError: nil,
            loopObservations: loopObservations
        )
    }
}

public enum AgentTimelineBuilder {
    public static func build(
        from messages: [Message],
        isStreaming: Bool,
        currentToolName: String?,
        lastError: String?,
        loopObservations: [ToolLoopObservation] = []
    ) -> [AgentTimelineRun] {
        var runs: [AgentTimelineRun] = []
        var currentPrompt: Message?
        var currentEntries: [AgentTimelineEntry] = []

        func flushCurrentRun() {
            guard currentPrompt != nil || !currentEntries.isEmpty else { return }
            let id = currentPrompt?.id.uuidString ?? currentEntries.first?.id ?? "run-\(runs.count)"
            runs.append(AgentTimelineRun(id: id, prompt: currentPrompt, entries: currentEntries))
            currentPrompt = nil
            currentEntries = []
        }

        for message in messages {
            switch message.role {
            case .user:
                flushCurrentRun()
                currentPrompt = message

            case .assistant:
                currentEntries.append(contentsOf: entries(from: message))

            case .tool:
                currentEntries.append(
                    .toolResult(
                        id: message.id.uuidString,
                        name: message.toolName ?? "tool",
                        content: text(from: message)
                    )
                )

            case .system:
                break
            }
        }

        if let currentToolName {
            currentEntries.append(.runningTool(id: "running-tool", name: currentToolName))
        } else if isStreaming, currentEntries.isEmpty {
            currentEntries.append(.pendingAssistant(id: "pending-assistant"))
        }

        if let lastError, !lastError.isEmpty {
            currentEntries.append(.error(id: "timeline-error", content: lastError))
        }

        for (index, observation) in loopObservations.enumerated() {
            currentEntries.append(
                .loop(
                    id: "loop-\(index)-\(observation.warningKey)",
                    level: observation.level.rawValue,
                    tool: observation.tool,
                    count: observation.count
                )
            )
        }

        flushCurrentRun()
        return runs
    }

    private static func entries(from message: Message) -> [AgentTimelineEntry] {
        var entries: [AgentTimelineEntry] = []

        for (index, block) in message.content.enumerated() {
            switch block {
            case let .thinking(thinking):
                guard !thinking.thinking.isEmpty else { continue }
                entries.append(
                    .assistant(
                        id: "\(message.id.uuidString)-thinking-\(index)",
                        content: "",
                        reasoning: thinking.thinking
                    )
                )

            case let .text(text):
                let extracted = ThinkingContentExtractor.extract(from: text.text)
                if extracted.hasThinking, !extracted.thinking.isEmpty {
                    entries.append(
                        .assistant(
                            id: "\(message.id.uuidString)-thinking-\(index)",
                            content: "",
                            reasoning: extracted.thinking
                        )
                    )
                }
                if !extracted.mainContent.isEmpty {
                    entries.append(
                        .assistant(
                            id: "\(message.id.uuidString)-text-\(index)",
                            content: extracted.mainContent,
                            reasoning: nil
                        )
                    )
                } else if !extracted.hasThinking, !text.text.isEmpty {
                    entries.append(
                        .assistant(
                            id: "\(message.id.uuidString)-text-\(index)",
                            content: text.text,
                            reasoning: nil
                        )
                    )
                }

            case let .toolCall(toolCall):
                let data = try? JSONEncoder().encode(toolCall.arguments)
                let arguments = data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                entries.append(
                    .toolCall(
                        id: "\(message.id.uuidString)-tool-\(index)",
                        name: toolCall.name,
                        arguments: arguments
                    )
                )

            case .image:
                continue
            }
        }

        return entries
    }

    private static func text(from message: Message) -> String {
        message.content.compactMap {
            if case let .text(text) = $0 {
                return ThinkingContentExtractor.extract(from: text.text).mainContent
            }
            return nil
        }.joined()
    }
}
