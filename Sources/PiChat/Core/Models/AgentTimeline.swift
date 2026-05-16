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

    public var id: String {
        switch self {
        case let .assistant(id, _, _): id
        case let .toolCall(id, _, _): id
        case let .toolResult(id, _, _): id
        case let .runningTool(id, _): id
        case let .pendingAssistant(id): id
        case let .error(id, _): id
        }
    }
}

public enum AgentTimelineBuilder {
    public static func build(
        from messages: [Message],
        isStreaming: Bool,
        currentToolName: String?,
        lastError: String?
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

        flushCurrentRun()
        return runs
    }

    private static func entries(from message: Message) -> [AgentTimelineEntry] {
        var entries: [AgentTimelineEntry] = []
        let textContent = text(from: message)
        let reasoning = message.content.compactMap {
            if case let .thinking(thinking) = $0 { thinking.thinking } else { nil }
        }.joined()
        let toolCalls = message.content.compactMap {
            if case let .toolCall(toolCall) = $0 { toolCall } else { nil }
        }

        for (index, toolCall) in toolCalls.enumerated() {
            let data = try? JSONEncoder().encode(toolCall.arguments)
            let arguments = data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            entries.append(
                .toolCall(
                    id: "\(message.id.uuidString)-tool-\(index)",
                    name: toolCall.name,
                    arguments: arguments
                )
            )
        }

        if !textContent.isEmpty || !reasoning.isEmpty {
            entries.append(
                .assistant(
                    id: "\(message.id.uuidString)-assistant",
                    content: textContent,
                    reasoning: reasoning.isEmpty ? nil : reasoning
                )
            )
        }

        return entries
    }

    private static func text(from message: Message) -> String {
        message.content.compactMap {
            if case let .text(text) = $0 { text.text } else { nil }
        }.joined()
    }
}
