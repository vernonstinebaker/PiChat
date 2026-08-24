import Foundation

public enum AgentEvent: Sendable {
    case agentStart
    case agentEnd
    case turnStart(index: Int)
    case turnEnd(index: Int)
    case messageStart(Message)
    case messageUpdate(Message)
    case messageEnd(Message)
    case toolExecutionStart(toolCallID: String, toolName: String)
    case toolProgress(toolCallID: String, toolName: String, partialOutput: String)
    case toolExecutionEnd(toolCallID: String, toolName: String, result: Result<String, Error>)
    case usageUpdate(ChatUsage)
    case error(String)
    /// The agent's request context was compacted; the payload is the new
    /// message array (summary + preserved tail). UIs should adopt it so the
    /// transcript — and whatever gets persisted from it — matches what the
    /// model actually sees.
    case messagesReplaced([Message])
    case loopObservation(ToolLoopObservation)
    case runEnd(RunOutcome)
    /// The server rejected a request for exceeding its context limit and the
    /// agent adopted that limit as the effective window before retrying.
    case contextWindowLearned(Int)
}

public struct RunOutcome: Sendable, Equatable {
    public enum Kind: String, Sendable {
        case completed
        case maxIterations
        case loopBreaker
        case error
        case aborted
    }

    public let kind: Kind
    public let promptTokens: Int
    public let cachedTokens: Int
    public let toolSchemaCount: Int

    public init(kind: Kind, promptTokens: Int, cachedTokens: Int, toolSchemaCount: Int) {
        self.kind = kind
        self.promptTokens = promptTokens
        self.cachedTokens = cachedTokens
        self.toolSchemaCount = toolSchemaCount
    }
}
