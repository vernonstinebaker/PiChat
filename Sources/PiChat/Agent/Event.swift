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
}
