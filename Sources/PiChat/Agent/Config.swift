import Foundation

public struct AgentConfig: Sendable {
    public var systemPrompt: String?
    public var maxToolIterations: Int
    public var temperature: Double?
    public var maxTokens: Int?
    public var queueCapacity: Int

    /// Fraction (0…1) of `maxToolIterations` at which a one-shot steering
    /// message is injected, giving the model room to conclude gracefully
    /// before the hard cap.  1.0 effectively disables the warning.
    /// Clamped to [0, 1] at init.
    public var softHandoffThreshold: Double

    /// Minimum `maxToolIterations` below which the soft-handoff warning is
    /// suppressed (caps like 3 or 4 would fire on the first turn and add
    /// noise rather than help).
    public var softHandoffMinCap: Int

    /// Maximum number of sub-agents that can run concurrently.
    public var maxSubAgentConcurrency: Int

    /// Sub-agent definitions available for delegation.
    public var subAgentDefinitions: [SubAgentDefinition]

    /// Factory for creating fresh provider instances for sub-agents.
    /// When nil, sub-agent delegation is unavailable.
    public var providerFactory: (@Sendable () async -> any Provider)?

    /// Maximum number of tools that may execute concurrently within a batch.
    /// Defaults to a host-scaled value clamped to [8, 64].
    public var maxConcurrentTools: Int

    /// Optional handler invoked before executing a tool. Return `.deny` to
    /// prevent execution and surface the reason as a tool error.
    public var toolApprovalHandler: ToolApprovalHandler?

    /// Whether to compact (summarize) old messages when context grows.
    public var compactionEnabled: Bool

    /// Estimated token threshold above which compaction triggers.
    public var compactionTokenThreshold: Int

    /// Model's context window in tokens. When set, the compactor triggers at
    /// `triggerFraction * contextWindow` instead of `compactionTokenThreshold`.
    public var contextWindow: Int?

    /// Fraction (0…1) of `contextWindow` at which compaction triggers.
    public var compactionTriggerFraction: Double

    /// Minimum duration between `.messageUpdate` emissions during streaming.
    /// Accumulates tokens over this interval to reduce UI churn.
    public var streamingBatchInterval: Duration

    /// Retry policy for transient mid-stream provider failures. The agent
    /// discards the partial assistant message and re-streams with identical
    /// context — no user-turn replay and no tool re-execution. Nil disables.
    public var streamRetryPolicy: RetryPolicy?

    /// Consecutive-occurrence count at which a repeated identical tool call
    /// earns a one-shot steering message. Values <= 1 disable the warn stage.
    public var loopWarnThreshold: Int

    /// Consecutive-occurrence count at which a repeated identical tool call is
    /// refused (vetoed) with an explanatory tool result. Values <= 1 disable
    /// the veto stage.
    public var loopVetoThreshold: Int

    /// Consecutive vetoes of the same signature before the run ends gracefully.
    public var loopBreakerVetoStreak: Int

    /// Soft cap on MCP tool schemas included in one request. Already-exposed
    /// names and exact mentions may exceed this; new matches fill remaining slots.
    public var maxMCPSchemasPerRequest: Int

    /// Whether the model-facing context meter is appended to each request.
    public var meterEnabled: Bool

    /// How much the model-facing context meter renders: `.full` adds usage and
    /// tool counts, `.short` keeps only context percent, turn and elapsed.
    public var meterDetail: ContextMeter.Detail

    /// Whether the `context` verb (inspect/prune own context) is advertised.
    public var contextToolEnabled: Bool

    public init(
        systemPrompt: String? = nil,
        maxToolIterations: Int = 50,
        temperature: Double? = nil,
        maxTokens: Int? = nil,
        queueCapacity: Int = 100,
        softHandoffThreshold: Double = 0.8,
        softHandoffMinCap: Int = 5,
        maxSubAgentConcurrency: Int = 3,
        subAgentDefinitions: [SubAgentDefinition] = [],
        providerFactory: (@Sendable () async -> any Provider)? = nil,
        maxConcurrentTools: Int? = nil,
        toolApprovalHandler: ToolApprovalHandler? = nil,
        compactionEnabled: Bool = false,
        compactionTokenThreshold: Int = 32000,
        contextWindow: Int? = nil,
        compactionTriggerFraction: Double = 0.85,
        streamingBatchInterval: Duration = .milliseconds(16),
        streamRetryPolicy: RetryPolicy? = .standard,
        loopWarnThreshold: Int = 2,
        loopVetoThreshold: Int = 3,
        loopBreakerVetoStreak: Int = 2,
        maxMCPSchemasPerRequest: Int = 8,
        meterEnabled: Bool = true,
        meterDetail: ContextMeter.Detail = .full,
        contextToolEnabled: Bool = true
    ) {
        self.systemPrompt = systemPrompt
        self.maxToolIterations = maxToolIterations
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.queueCapacity = queueCapacity
        self.softHandoffThreshold = min(1.0, max(0.0, softHandoffThreshold))
        self.softHandoffMinCap = softHandoffMinCap
        self.maxSubAgentConcurrency = maxSubAgentConcurrency
        self.subAgentDefinitions = subAgentDefinitions
        self.providerFactory = providerFactory
        self.maxConcurrentTools = maxConcurrentTools ?? resolveDefaultConcurrentToolLimit()
        self.toolApprovalHandler = toolApprovalHandler
        self.compactionEnabled = compactionEnabled
        self.compactionTokenThreshold = compactionTokenThreshold
        self.contextWindow = contextWindow
        self.compactionTriggerFraction = min(1.0, max(0.0, compactionTriggerFraction))
        self.streamingBatchInterval = streamingBatchInterval
        self.streamRetryPolicy = streamRetryPolicy
        self.loopWarnThreshold = loopWarnThreshold
        self.loopVetoThreshold = loopVetoThreshold
        self.loopBreakerVetoStreak = loopBreakerVetoStreak
        self.maxMCPSchemasPerRequest = max(1, maxMCPSchemasPerRequest)
        self.meterEnabled = meterEnabled
        self.meterDetail = meterDetail
        self.contextToolEnabled = contextToolEnabled
    }

    public func overlaying(
        systemPrompt: String?,
        temperature: Double?,
        maxTokens: Int?,
        contextWindow: Int?,
        compactionEnabled: Bool,
        compactionTriggerFraction: Double = 0.85,
        meterEnabled: Bool = true,
        meterDetail: ContextMeter.Detail = .full
    ) -> AgentConfig {
        var copy = self
        copy.systemPrompt = systemPrompt
        copy.temperature = temperature
        copy.maxTokens = maxTokens
        copy.contextWindow = contextWindow
        copy.compactionEnabled = compactionEnabled
        copy.compactionTriggerFraction = compactionTriggerFraction
        copy.meterEnabled = meterEnabled
        copy.meterDetail = meterDetail
        return copy
    }
}

/// Minimum concurrent tool parallelism regardless of host CPUs.
private let MIN_CONCURRENT_TOOLS = 8
/// Maximum auto-derived concurrent tool parallelism.
private let MAX_AUTO_CONCURRENT_TOOLS = 64

func resolveDefaultConcurrentToolLimit() -> Int {
    let processors = ProcessInfo.processInfo.processorCount
    return max(MIN_CONCURRENT_TOOLS, min(MAX_AUTO_CONCURRENT_TOOLS, processors))
}

// MARK: - Tool Approval

/// Details for a pending tool approval request.
public struct ToolApprovalRequest: Sendable {
    public let toolCallID: String
    public let toolName: String
    public let arguments: String

    public init(toolCallID: String, toolName: String, arguments: String) {
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.arguments = arguments
    }
}

/// Decision returned by a tool approval handler.
public enum ToolApprovalDecision: Sendable {
    case allow
    case deny(reason: String)
}

/// Handler invoked before executing a tool when approval is required.
public typealias ToolApprovalHandler = @Sendable (ToolApprovalRequest) async -> ToolApprovalDecision
