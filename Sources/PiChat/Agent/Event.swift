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
}
