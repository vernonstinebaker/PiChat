import Foundation

public enum ExtensionEvent: Sendable {
    case agentStart(sessionID: String)
    case agentEnd
    case turnStart
    case turnEnd
    case context([Message])
    case beforeToolCall(toolCall: ToolCall)
    case afterToolCall(toolCall: ToolCall, result: String)
}

public enum ExtensionResponse: Sendable {
    case modifiedMessages([Message])
    case modifiedResult(String)
    case none
}

public protocol Extension: Sendable {
    var id: String { get }
    var name: String { get }
    var tools: [any Tool] { get }

    func handleEvent(_ event: ExtensionEvent) async -> ExtensionResponse?
}
