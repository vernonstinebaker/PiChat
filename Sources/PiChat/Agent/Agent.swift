import Foundation
import os.log

/// Maximum messages retained in agent history to prevent unbounded growth.
let MAX_AGENT_MESSAGES = 1000

let agentLog = Logger(subsystem: "plus.agility.PiChat", category: "Agent")

private enum ChannelPolarity {
    case undetermined(textChunks: Int)
    case normal
    case inverted

    mutating func recordTextChunk() {
        guard case let .undetermined(textChunks) = self else { return }
        self = .undetermined(textChunks: textChunks + 1)
    }
}

private enum TurnStreamOutcome {
    case completed
    case aborted
    case retryableFailure(Error)
    case contextOverflow(limit: Int)
    case terminalFailure(Error)
}

struct TurnStreamState {
    var assistantMessageID: UUID
    var assistantMessage: Message
    var emittedAssistantStart = false
    var streamToolCalls: [StreamToolCall] = []
    private var polarity: ChannelPolarity = .undetermined(textChunks: 0)
    var streamDone = false
    var lastEmitTime: ContinuousClock.Instant?

    init() {
        let id = UUID()
        assistantMessageID = id
        assistantMessage = Message(id: id, role: .assistant, content: [])
    }

    mutating func resetAttempt() {
        assistantMessage = Message(id: assistantMessageID, role: .assistant, content: [])
        streamToolCalls = []
        polarity = .undetermined(textChunks: 0)
        streamDone = false
        lastEmitTime = nil
    }

    mutating func recordTextChunk() {
        polarity.recordTextChunk()
    }

    mutating func applyThinkingDelta(_ thinking: String) {
        switch polarity {
        case let .undetermined(textChunks) where textChunks > 0:
            invertChannels(thinkingText: thinking, in: &assistantMessage.content)
            polarity = .inverted
        case .undetermined:
            appendThinkingDelta(thinking, to: &assistantMessage.content)
            polarity = .normal
        case .inverted:
            appendTextDelta(thinking, to: &assistantMessage.content)
        case .normal:
            appendThinkingDelta(thinking, to: &assistantMessage.content)
        }
    }
}

public actor Agent {
    public let provider: any Provider
    public var tools: ToolRegistry
    public var messages: [Message]
    public var config: AgentConfig
    public var queue: MessageQueue
    public let artifactCache: ToolOutputCache
    public var visionDisabledModels: Set<String>
    var isRunning = false
    var exposedMCPNames: Set<String> = []
    /// Calibration of the token estimator against provider-reported
    /// `prompt_tokens`. 1.0 trusts the heuristic; grows when the real
    /// tokenizer is denser than the estimate.
    var tokenCalibration: Double = 1.0
    /// Context limit observed from a server rejection; overrides the
    /// catalog-resolved window, which can advertise model capability
    /// instead of the configured KV-cache size.
    var learnedContextWindow: Int?
    var lastRequestSchemaCount = 0

    var effectiveContextWindow: Int? {
        learnedContextWindow ?? config.contextWindow
    }

    public init(
        provider: any Provider,
        tools: ToolRegistry,
        config: AgentConfig = AgentConfig(),
        artifactCache: ToolOutputCache = ToolOutputCache(),
        visionDisabledModels: Set<String> = [],
        initialMessages: [Message] = []
    ) {
        self.provider = provider
        self.tools = tools
        messages = initialMessages
        self.config = config
        self.artifactCache = artifactCache
        self.visionDisabledModels = visionDisabledModels
        queue = MessageQueue(onOverflow: { agentLog.warning("\($0)") })
    }
}

extension Agent {
    func runLoop(
        abort: AbortSignal?,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async throws {
        trimMessagesIfNeeded()
        var run = AgentRunState(
            abort: abort,
            continuation: continuation,
            format: ModelFormatConfig.detect(for: provider.modelID),
            loopTracker: ToolLoopTracker(
                warnThreshold: config.loopWarnThreshold,
                vetoThreshold: config.loopVetoThreshold,
                breakerVetoStreak: config.loopBreakerVetoStreak
            )
        )

        while run.turnIndex < config.maxToolIterations {
            if isStopRequested(run.abort) {
                agentLog.debug("Agent.run loop exiting: abort at turn start")
                run.finishRun(.aborted)
                return
            }

            await compactContextIfNeeded(continuation: run.continuation)
            await clampContextIfNeeded(continuation: run.continuation)
            run.turnIndex += 1
            run.didSendSoftHandoff = checkSoftHandoff(
                turnIndex: run.turnIndex,
                didSendSoftHandoff: run.didSendSoftHandoff
            )
            run.continuation.yield(.turnStart(index: run.turnIndex))
            emitSteeringMessages(run: &run)

            guard try await runTurn(run: &run) else { return }
        }

        emitMaxIterationsClosure(run: &run)
    }

    func runTurn(run: inout AgentRunState) async throws -> Bool {
        var turn = TurnStreamState()
        switch await streamTurn(run: &run, turn: &turn) {
        case .completed:
            break
        case .aborted:
            persistPartialIfNeeded(run: &run, turn: &turn)
            run.finishRun(.aborted)
            return false
        case let .terminalFailure(error), let .retryableFailure(error):
            return try handleTerminalStreamFailure(error, run: &run)
        case let .contextOverflow(limit):
            run.didRetryContextOverflow = true
            await recoverFromContextOverflow(limit: limit, continuation: run.continuation)
            return true
        }

        persistPartialIfNeeded(run: &run, turn: &turn)
        let allToolCalls = parseToolCalls(
            turn.streamToolCalls,
            assistantMessageID: turn.assistantMessageID
        )
        guard !allToolCalls.isEmpty else {
            return handleNoToolCalls(run: &run)
        }
        guard
            let allowedCalls = applyLoopDetection(
                allToolCalls: allToolCalls,
                tracker: &run.loopTracker,
                continuation: run.continuation
            ) else
        {
            run.finishRun(.loopBreaker)
            return false
        }
        await executeTurnTools(
            allToolCalls: allToolCalls,
            allowedCalls: allowedCalls,
            run: &run
        )
        return true
    }

    private func streamTurn(
        run: inout AgentRunState,
        turn: inout TurnStreamState
    ) async -> TurnStreamOutcome {
        run.streamAttempt = 0
        while true {
            run.streamAttempt += 1
            let attempt = run.streamAttempt
            turn.resetAttempt()
            let outcome = await streamAttempt(run: &run, turn: &turn)
            switch outcome {
            case .completed, .aborted, .terminalFailure:
                return outcome
            case let .retryableFailure(error):
                guard let policy = config.streamRetryPolicy else {
                    return .terminalFailure(error)
                }
                agentLog.info(
                    "Transient stream failure (attempt \(attempt)/\(policy.maxAttempts)); resuming"
                )
                do {
                    try await Task.sleep(for: .seconds(policy.delay(forAttempt: attempt)))
                } catch {
                    return .aborted
                }
                if isStopRequested(run.abort) { return .aborted }
            case let .contextOverflow(limit):
                run.didRetryContextOverflow = true
                await recoverFromContextOverflow(limit: limit, continuation: run.continuation)
            }
        }
    }

    private func streamAttempt(
        run: inout AgentRunState,
        turn: inout TurnStreamState
    ) async -> TurnStreamOutcome {
        let request = requestWithMeter(
            turnIndex: run.turnIndex,
            elapsed: run.runStart.duration(to: ContinuousClock().now),
            promptTokens: run.lastPromptTokens,
            cachedTokens: run.lastCachedTokens,
            completionTokens: run.lastCompletionTokens
        )
        lastRequestSchemaCount = request.toolDefs.count
        let stream = provider.stream(
            model: provider.modelID,
            messages: request.messages,
            tools: request.toolDefs,
            options: StreamOptions(
                temperature: config.temperature,
                maxTokens: config.maxTokens,
                thinkingEnabled: run.format.requiresReasoningContent,
                visionDisabledModels: visionDisabledModels
            )
        )
        do {
            for try await event in stream {
                if isStopRequested(run.abort) { return .aborted }
                if let outcome = handleStreamEvent(event, run: &run, turn: &turn, request: request) {
                    return outcome
                }
            }
            return .completed
        } catch {
            return resolveStreamFailure(error, run: &run, announced: false)
        }
    }

    private func handleStreamEvent(
        _ event: StreamEvent,
        run: inout AgentRunState,
        turn: inout TurnStreamState,
        request: ModelRequest
    ) -> TurnStreamOutcome? {
        switch event {
        case let .textDelta(text):
            applyTextDelta(text, run: &run, turn: &turn)
        case let .thinkingDelta(thinking):
            applyThinkingDelta(thinking, run: &run, turn: &turn)
        case let .toolCallStart(id, name):
            turn.streamToolCalls.append(StreamToolCall(id: id, name: name, argumentsJSON: ""))
        case let .toolCallDelta(delta):
            applyToolCallDelta(delta, turn: &turn)
        case let .usage(usage):
            applyUsage(usage, request: request, run: &run)
        case let .servedModel(served):
            applyServedModel(served, run: &run)
        case let .done(reason):
            finalizeTurnMessage(reason: reason, run: &run, turn: &turn)
        case let .error(error):
            return resolveStreamFailure(error, run: &run, announced: true)
        case .start, .thinkingEnd, .toolCallEnd:
            break
        }
        return nil
    }

    private func resolveStreamFailure(
        _ error: Error,
        run: inout AgentRunState,
        announced: Bool
    ) -> TurnStreamOutcome {
        if
            let policy = config.streamRetryPolicy,
            run.streamAttempt < policy.maxAttempts,
            RetryClassifier.isRetryable(error)
        {
            return .retryableFailure(error)
        }
        if let limit = parseContextLengthLimit(error.localizedDescription), !run.didRetryContextOverflow {
            return .contextOverflow(limit: limit)
        }
        if announced {
            run.continuation.yield(.error(error.localizedDescription))
        }
        return .terminalFailure(error)
    }
}
