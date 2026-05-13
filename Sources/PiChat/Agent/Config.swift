import Foundation

public struct AgentConfig: Sendable {
    public var systemPrompt: String?
    public var maxToolIterations: Int

    public init(
        systemPrompt: String? = nil,
        maxToolIterations: Int = 50
    ) {
        self.systemPrompt = systemPrompt
        self.maxToolIterations = maxToolIterations
    }
}
