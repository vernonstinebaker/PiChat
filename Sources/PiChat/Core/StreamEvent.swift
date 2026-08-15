import Foundation

public enum FinishReason: String, Codable, Sendable, Equatable {
    case stop
    case length
    case toolCalls = "tool_calls"
    case contentFilter = "content_filter"
    case error
    case aborted
}

public enum StreamEvent: Sendable {
    case start
    case textDelta(String)
    case thinkingDelta(String)
    case thinkingEnd
    case toolCallStart(id: String, name: String)
    case toolCallDelta(delta: String)
    case toolCallEnd
    case usage(ChatUsage)
    case done(finishReason: FinishReason)
    case servedModel(String)
    case error(Error)
}

extension StreamEvent: CustomStringConvertible {
    public var description: String {
        switch self {
        case .start:
            "start"
        case let .textDelta(text):
            "textDelta(\"\(text.prefix(20))\")"
        case .thinkingDelta:
            "thinkingDelta"
        case .thinkingEnd:
            "thinkingEnd"
        case let .toolCallStart(id, name):
            "toolCallStart(\(name) #\(id))"
        case .toolCallDelta:
            "toolCallDelta"
        case .toolCallEnd:
            "toolCallEnd"
        case let .usage(u):
            "usage(\(u.totalTokens) tokens)"
        case let .done(reason):
            "done(\(reason.rawValue))"
        case let .servedModel(model):
            "servedModel(\"\(model)\")"
        case let .error(e):
            "error(\(e.localizedDescription))"
        }
    }
}
