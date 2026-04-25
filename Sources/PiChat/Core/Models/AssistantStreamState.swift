import Foundation

public struct AssistantStreamState: Equatable, Sendable {
    public var reasoning: String = ""
    public var content: String = ""
    public var rawMergedContent: String = ""
    public var isUsingStructuredReasoning: Bool = false

    public var hasReasoning: Bool {
        !reasoning.isEmpty
    }

    public init() {}

    public mutating func reset() {
        reasoning = ""
        content = ""
        rawMergedContent = ""
        isUsingStructuredReasoning = false
    }
}
