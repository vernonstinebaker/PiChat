import Foundation

public struct AgentConfig: Sendable {
    public var systemPrompt: String?
    public var maxToolIterations: Int
    public var temperature: Double?
    public var maxTokens: Int?
    public var queueCapacity: Int

    public init(
        systemPrompt: String? = nil,
        maxToolIterations: Int = 50,
        temperature: Double? = nil,
        maxTokens: Int? = nil,
        queueCapacity: Int = 100
    ) {
        self.systemPrompt = systemPrompt
        self.maxToolIterations = maxToolIterations
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.queueCapacity = queueCapacity
    }
}
