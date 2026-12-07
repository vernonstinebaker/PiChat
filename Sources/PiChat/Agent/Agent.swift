import Foundation
import os.log

/// Maximum messages retained in agent history to prevent unbounded growth.
let MAX_AGENT_MESSAGES = 1000

let agentLog = Logger(subsystem: "plus.agility.PiChat", category: "Agent")

/// Events produced by the concurrent tool batch runner.
/// `.abort` means the user explicitly stopped the run and all in-flight tools
/// must be cancelled. `.signalLost` means the `AbortSignal` was deallocated
/// before anyone aborted; the tools are allowed to keep running because there
/// is no longer anyone who can request cancellation.
private enum ToolBatchEvent {
    case abort
    case signalLost
    case result(ToolCall, Result<ToolOutput, Error>)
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

    public nonisolated func run(
        input: String,
        abort: AbortSignal? = nil
    ) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await self._runWithContinuation(
                    input: input,
                    abort: abort,
                    continuation: continuation
                )
                if !Task.isCancelled {
                    continuation.finish()
                }
            }
            continuation.onTermination = { @Sendable _ in
                agentLog.debug("Agent.run stream continuation terminated – cancelling agent task")
                task.cancel()
            }
        }
    }

    public nonisolated func run(
        messages: [Message],
        abort: AbortSignal? = nil
    ) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await self._runMessagesWithContinuation(
                    messages: messages,
                    abort: abort,
                    continuation: continuation
                )
                if !Task.isCancelled {
                    continuation.finish()
                }
            }
            continuation.onTermination = { @Sendable _ in
                agentLog.debug("Agent.runMessages stream continuation terminated – cancelling agent task")
                task.cancel()
            }
        }
    }

    func runLoop(
        abort: AbortSignal?,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async throws {
        trimMessagesIfNeeded()
        let runStart = ContinuousClock().now
        var turnIndex = 0
        var format = ModelFormatConfig.detect(for: provider.modelID)
        var loopTracker = ToolLoopTracker(
            warnThreshold: config.loopWarnThreshold,
            vetoThreshold: config.loopVetoThreshold,
            breakerVetoStreak: config.loopBreakerVetoStreak
        )
        var didSendSoftHandoff = false
        var didRetryContextOverflow = false
        var runPromptTokens = 0
        var runCachedTokens = 0
        var runMaxSchemas = 0
        var lastPromptTokens = 0
        var lastCachedTokens = 0
        var lastCompletionTokens = 0
        func finishRun(_ kind: RunOutcome.Kind) {
            continuation.yield(.runEnd(RunOutcome(
                kind: kind,
                promptTokens: runPromptTokens,
                cachedTokens: runCachedTokens,
                toolSchemaCount: runMaxSchemas
            )))
        }

        while turnIndex < config.maxToolIterations {
            if let abort, abort.isAborted {
                agentLog.debug("Agent.run loop exiting: abort signal set at turn start")
                finishRun(.aborted)
                return
            }
            if Task.isCancelled {
                agentLog.debug("Agent.run loop exiting: Task.isCancelled at turn start")
                finishRun(.aborted)
                return
            }

            await compactContextIfNeeded(continuation: continuation)
            await clampContextIfNeeded(continuation: continuation)

            turnIndex += 1

            didSendSoftHandoff = checkSoftHandoff(
                turnIndex: turnIndex,
                didSendSoftHandoff: didSendSoftHandoff
            )

            continuation.yield(.turnStart(index: turnIndex))

            let steeringMessages = queue.popSteering()
            for msg in steeringMessages {
                messages.append(msg)
                continuation.yield(.messageStart(msg))
                continuation.yield(.messageEnd(msg))
            }

            var assistantMessage = Message(id: UUID(), role: .assistant, content: [])
            var emittedAssistantStart = false
            var streamToolCalls: [StreamToolCall] = []
            var streamError: Error?
            var streamDone = false
            var isInverted = false
            var textChunksBeforeThinking = 0
            var assistantMessageID = assistantMessage.id
            let clock = ContinuousClock()
            var lastEmitTime: ContinuousClock.Instant?

            func emitAssistantUpdate() {
                guard !assistantMessage.content.isEmpty else { return }
                let now = clock.now
                if let last = lastEmitTime, now - last < config.streamingBatchInterval {
                    return
                }
                lastEmitTime = now
                if emittedAssistantStart {
                    continuation.yield(.messageUpdate(assistantMessage))
                } else {
                    emittedAssistantStart = true
                    continuation.yield(.messageStart(assistantMessage))
                }
            }

            func persistPartialIfNeeded() {
                guard emittedAssistantStart, !streamDone else { return }
                normalizeTextToolCalls(in: &assistantMessage.content)
                normalizeAssistantContent(&assistantMessage.content)
                messages.append(assistantMessage)
                trimMessagesIfNeeded()
                continuation.yield(.messageEnd(assistantMessage))
                streamDone = true
            }

            let streamRetryPolicy = config.streamRetryPolicy
            var streamAttempt = 0

            streamLoop: while true {
                streamAttempt += 1
                assistantMessage = Message(id: assistantMessageID, role: .assistant, content: [])
                streamToolCalls = []
                streamError = nil
                streamDone = false
                isInverted = false
                textChunksBeforeThinking = 0
                lastEmitTime = nil

                let request = requestWithMeter(
                    turnIndex: turnIndex,
                    elapsed: runStart.duration(to: ContinuousClock().now),
                    promptTokens: lastPromptTokens,
                    cachedTokens: lastCachedTokens,
                    completionTokens: lastCompletionTokens
                )
                lastRequestSchemaCount = request.toolDefs.count
                let stream = provider.stream(
                    model: provider.modelID,
                    messages: request.messages,
                    tools: request.toolDefs,
                    options: StreamOptions(
                        temperature: config.temperature,
                        maxTokens: config.maxTokens,
                        thinkingEnabled: format.requiresReasoningContent,
                        visionDisabledModels: visionDisabledModels
                    )
                )

                do {
                    for try await event in stream {
                        if let abort, abort.isAborted {
                            agentLog.debug("Agent.run stream exiting: abort signal set")
                            persistPartialIfNeeded()
                            finishRun(.aborted)
                            return
                        }
                        if Task.isCancelled {
                            agentLog.debug("Agent.run stream exiting: Task.isCancelled")
                            persistPartialIfNeeded()
                            finishRun(.aborted)
                            return
                        }

                        switch event {
                        case .start:
                            break
                        case let .textDelta(text):
                            if !isInverted {
                                textChunksBeforeThinking += 1
                            }
                            appendTextDelta(text, to: &assistantMessage.content)
                            emitAssistantUpdate()
                        case let .thinkingDelta(thinking):
                            if !isInverted, textChunksBeforeThinking > 0 {
                                // Inverted pattern: text accumulated before first thinkingDelta.
                                // The accumulated text is the reasoning; the thinkingDelta text is the answer.
                                invertChannels(thinkingText: thinking, in: &assistantMessage.content)
                                isInverted = true
                            } else if isInverted {
                                // Subsequent thinkingDelta in inverted mode → it's more answer text.
                                appendTextDelta(thinking, to: &assistantMessage.content)
                            } else {
                                // Normal case: thinkingDelta arrives before any textDelta.
                                appendThinkingDelta(thinking, to: &assistantMessage.content)
                            }
                            emitAssistantUpdate()
                        case .thinkingEnd:
                            break
                        case let .toolCallStart(id, name):
                            streamToolCalls.append(StreamToolCall(id: id, name: name, argumentsJSON: ""))
                        case let .toolCallDelta(delta):
                            if var last = streamToolCalls.popLast() {
                                last.argumentsJSON += delta
                                streamToolCalls.append(last)
                            }
                        case .toolCallEnd:
                            break
                        case let .usage(usage):
                            let stamped = usage.stampingSchemaCount(request.toolDefs.count)
                            runPromptTokens += stamped.promptTokens
                            runCachedTokens += stamped.cachedTokens
                            runMaxSchemas = max(runMaxSchemas, stamped.toolSchemaCount)
                            lastPromptTokens = stamped.promptTokens
                            lastCachedTokens = stamped.cachedTokens
                            lastCompletionTokens = stamped.completionTokens
                            updateTokenCalibration(
                                measured: usage.promptTokens,
                                predicted: request.predictedTokens
                            )
                            continuation.yield(.usageUpdate(stamped))
                        case let .servedModel(served):
                            let requestedModelID = provider.modelID
                            if !isSameModelIdentity(served, requested: requestedModelID) {
                                agentLog.warning(
                                    "Server served model \(served) but \(requestedModelID) was requested; re-detecting format config"
                                )
                                format = ModelFormatConfig.detect(for: served)
                            }
                        case let .done(reason):
                            streamDone = true
                            if reason == .toolCalls {
                                // Preserve compatibility-style <think>...</think> reasoning before removing
                                // any text preamble that should not be sent back on the tool follow-up turn.
                                normalizeAssistantContent(&assistantMessage.content)
                                // Some models (e.g. GLM-4.7-Flash) stream a text preamble ("I'll call the
                                // tool for you…") before emitting the actual tool_calls chunk.  That text
                                // must not be sent back as request context, but it should remain visible
                                // in the activity stream.
                                if let activityMessage = activityOnlyMessage(from: assistantMessage) {
                                    messages.append(activityMessage)
                                    trimMessagesIfNeeded()
                                    if emittedAssistantStart {
                                        continuation.yield(.messageEnd(activityMessage))
                                    } else {
                                        continuation.yield(.messageStart(activityMessage))
                                        continuation.yield(.messageEnd(activityMessage))
                                    }

                                    assistantMessage.content.removeAll {
                                        if case .text = $0 {
                                            return true
                                        }
                                        return false
                                    }
                                    assistantMessage = Message(role: .assistant, content: assistantMessage.content)
                                    assistantMessageID = assistantMessage.id
                                    emittedAssistantStart = false
                                } else {
                                    assistantMessage.content.removeAll {
                                        if case .text = $0 {
                                            return true
                                        }
                                        return false
                                    }
                                }
                                appendToolCallBlocks(streamToolCalls, to: &assistantMessage.content)
                            } else {
                                normalizeTextToolCalls(in: &assistantMessage.content)
                                normalizeAssistantContent(&assistantMessage.content)
                            }
                            guard !assistantMessage.content.isEmpty else { break }
                            messages.append(assistantMessage)
                            trimMessagesIfNeeded()
                            if emittedAssistantStart {
                                continuation.yield(.messageEnd(assistantMessage))
                            } else {
                                continuation.yield(.messageStart(assistantMessage))
                                continuation.yield(.messageEnd(assistantMessage))
                            }
                        case let .error(error):
                            if
                                let streamRetryPolicy,
                                streamAttempt < streamRetryPolicy.maxAttempts,
                                RetryClassifier.isRetryable(error)
                            {
                                agentLog.info(
                                    "Transient stream failure (attempt \(streamAttempt)/\(streamRetryPolicy.maxAttempts)); resuming"
                                )
                                try await Task.sleep(for: .seconds(
                                    streamRetryPolicy.delay(forAttempt: streamAttempt)
                                ))
                                if let abort, abort.isAborted {
                                    persistPartialIfNeeded()
                                    return
                                }
                                if Task.isCancelled {
                                    persistPartialIfNeeded()
                                    return
                                }
                                continue streamLoop
                            }
                            streamError = error
                            let recoverableOverflow = !didRetryContextOverflow
                                && parseContextLengthLimit(error.localizedDescription) != nil
                            if !recoverableOverflow {
                                continuation.yield(.error(error.localizedDescription))
                            }
                        }
                    }

                } catch {
                    if
                        let streamRetryPolicy,
                        streamAttempt < streamRetryPolicy.maxAttempts,
                        RetryClassifier.isRetryable(error)
                    {
                        agentLog.info(
                            "Transient stream failure (attempt \(streamAttempt)/\(streamRetryPolicy.maxAttempts)); resuming"
                        )
                        try await Task.sleep(for: .seconds(
                            streamRetryPolicy.delay(forAttempt: streamAttempt)
                        ))
                        if let abort, abort.isAborted {
                            persistPartialIfNeeded()
                            finishRun(.aborted)
                            return
                        }
                        if Task.isCancelled {
                            persistPartialIfNeeded()
                            finishRun(.aborted)
                            return
                        }
                        continue streamLoop
                    }
                    if
                        let limit = parseContextLengthLimit(error.localizedDescription),
                        !didRetryContextOverflow
                    {
                        didRetryContextOverflow = true
                        await recoverFromContextOverflow(limit: limit, continuation: continuation)
                        continue streamLoop
                    }
                    finishRun(.error)
                    throw error
                }

                break streamLoop
            }

            if let error = streamError {
                let errorText = error.localizedDescription
                if isVisionUnsupportedError(errorText) {
                    let modelID = provider.modelID
                    agentLog.info("Vision not supported for \(modelID); disabling and retrying")
                    visionDisabledModels.insert(modelID)
                    stripImagesFromHistory()
                    trimMessagesIfNeeded()
                    continue
                }
                if let limit = parseContextLengthLimit(errorText), !didRetryContextOverflow {
                    didRetryContextOverflow = true
                    await recoverFromContextOverflow(limit: limit, continuation: continuation)
                    continue
                }
                finishRun(.error)
                throw PiChatError.wrapProviderError(error, providerName: provider.name)
            }

            persistPartialIfNeeded()

            let allToolCalls = parseToolCalls(streamToolCalls, assistantMessageID: assistantMessageID)
            if allToolCalls.isEmpty {
                let followUp = queue.popFollowUp()
                if followUp.isEmpty {
                    finishRun(.completed)
                    return
                }
                for msg in followUp {
                    messages.append(msg)
                }
                continue
            }

            guard
                let allowedCalls = applyLoopDetection(
                    allToolCalls: allToolCalls,
                    tracker: &loopTracker,
                    continuation: continuation
                ) else
            {
                finishRun(.loopBreaker)
                return
            }
            let scheduler = ToolScheduler()
            let batches = scheduler.planBatches(allowedCalls)
            let localTools = tools
            let maxConcurrent = config.maxConcurrentTools
            var abortedDuringTools = false
            for batch in batches {
                if let abort, abort.isAborted {
                    agentLog.debug("Tool batch skipped: abort signal set before batch")
                    abortedDuringTools = true
                    break
                }
                // Process batch in sub-batches to respect maxConcurrentTools.
                var batchIndex = 0
                while batchIndex < batch.count {
                    let subBatchEnd = min(batchIndex + maxConcurrent, batch.count)
                    let subBatch = Array(batch[batchIndex ..< subBatchEnd])
                    await withTaskGroup(of: ToolBatchEvent.self) { group in
                        var pendingToolResults = 0
                        for call in subBatch {
                            if let abort, abort.isAborted {
                                agentLog.debug("Tool \(call.name) skipped: abort signal set before launch")
                                abortedDuringTools = true
                                break
                            }
                            continuation.yield(.toolExecutionStart(
                                toolCallID: call.id,
                                toolName: call.name
                            ))

                            // Tool approval gate.
                            if let handler = config.toolApprovalHandler {
                                let request = ToolApprovalRequest(
                                    toolCallID: call.id,
                                    toolName: call.name,
                                    arguments: call.argumentsJSON
                                )
                                let decision = await handler(request)
                                if case let .deny(reason) = decision {
                                    continuation.yield(.toolExecutionEnd(
                                        toolCallID: call.id,
                                        toolName: call.name,
                                        result: .failure(ToolError.executionFailed(
                                            ToolApprovalDenialError(reason: reason)
                                        ))
                                    ))
                                    let deniedMessage = Message(
                                        role: .tool,
                                        content: [.text(TextContent(text: "Error: Tool denied: \(reason)"))],
                                        toolCallID: call.id,
                                        toolName: call.name
                                    )
                                    messages.append(deniedMessage)
                                    continuation.yield(.messageStart(deniedMessage))
                                    continuation.yield(.messageEnd(deniedMessage))
                                    continue
                                }
                            }

                            group.addTask {
                                if let abort, abort.isAborted {
                                    agentLog.debug("Tool \(call.name) task aborted before execution: abort signal set")
                                    return .result(
                                        call,
                                        .failure(ToolError.executionFailed(ToolAbortError.aborted))
                                    )
                                }
                                do {
                                    agentLog.debug("Tool \(call.name) starting execution")
                                    let result = try await localTools.executeOutput(toolCall: call)
                                    if Task.isCancelled {
                                        let abortSet = abort?.isAborted ?? false
                                        agentLog
                                            .warning(
                                                "Tool \(call.name) task cancelled after execution (abortSignalSet=\(abortSet))"
                                            )
                                        return .result(
                                            call,
                                            .failure(ToolError.executionFailed(
                                                abortSet ? ToolAbortError.aborted : ToolAbortError
                                                    .unexpectedCancellation
                                            ))
                                        )
                                    }
                                    agentLog.debug("Tool \(call.name) finished execution successfully")
                                    return .result(call, .success(result))
                                } catch is CancellationError {
                                    let abortSet = abort?.isAborted ?? false
                                    agentLog
                                        .warning(
                                            "Tool \(call.name) caught CancellationError (abortSignalSet=\(abortSet))"
                                        )
                                    return .result(
                                        call,
                                        .failure(ToolError.executionFailed(
                                            abortSet ? ToolAbortError.aborted : ToolAbortError.unexpectedCancellation
                                        ))
                                    )
                                } catch {
                                    agentLog.error("Tool \(call.name) execution error: \(error.localizedDescription)")
                                    return .result(call, .failure(error))
                                }
                            }
                            pendingToolResults += 1
                        }

                        // Add a waiter that cancels the entire batch the moment the
                        // user explicitly aborts. If the signal is deallocated first
                        // (e.g. the view model is replaced), the tools keep running.
                        if let abort, pendingToolResults > 0 {
                            group.addTask {
                                let wasAborted = await abort.wait()
                                return wasAborted ? .abort : .signalLost
                            }
                        }

                        let truncator = ToolOutputTruncator()
                        let artifactRedactor = ToolOutputArtifactRedactor()
                        while pendingToolResults > 0 {
                            if Task.isCancelled {
                                agentLog.warning("Tool batch runner Task.isCancelled while waiting for results")
                                abortedDuringTools = true
                                group.cancelAll()
                            }
                            guard let event = await group.next() else {
                                agentLog
                                    .warning(
                                        "Tool batch runner group.next() returned nil with \(pendingToolResults) pending results"
                                    )
                                break
                            }
                            switch event {
                            case .abort:
                                agentLog.debug("Tool batch runner received .abort event")
                                abortedDuringTools = true
                                group.cancelAll()
                                continue
                            case .signalLost:
                                agentLog
                                    .debug(
                                        "Tool batch runner abort signal deallocated without explicit abort; continuing"
                                    )
                                continue
                            case let .result(call, result):
                                pendingToolResults -= 1
                                await handleToolResult(
                                    call: call,
                                    result: result,
                                    truncator: truncator,
                                    artifactRedactor: artifactRedactor,
                                    continuation: continuation
                                )
                            }
                        }
                        group.cancelAll()
                    }
                    batchIndex = subBatchEnd
                }
            }
            for call in allowedCalls {
                loopTracker.recordExecuted(call)
            }
            // Emit "Tool execution aborted" for any tools that were skipped
            // because the abort signal fired between batches.
            if abortedDuringTools {
                for call in allToolCalls {
                    // Only emit for calls that don't already have a tool result message.
                    let alreadyHasResult = messages.contains {
                        $0.role == .tool && $0.toolCallID == call.id
                    }
                    guard !alreadyHasResult else { continue }
                    let abortResult = Result<String, Error>.failure(ToolError.executionFailed(ToolAbortError.aborted))
                    continuation.yield(.toolExecutionEnd(
                        toolCallID: call.id,
                        toolName: call.name,
                        result: abortResult
                    ))
                    let abortMessage = Message(
                        role: .tool,
                        content: [.text(TextContent(text: "Error: \(ToolAbortError.aborted.localizedDescription)"))],
                        toolCallID: call.id,
                        toolName: call.name
                    )
                    messages.append(abortMessage)
                    continuation.yield(.messageStart(abortMessage))
                    continuation.yield(.messageEnd(abortMessage))
                }
            }

            continuation.yield(.turnEnd(index: turnIndex))
        }

        let closure = Message(
            role: .assistant,
            content: [.text(TextContent(text:
                "Stopped: reached the maximum number of tool-call turns "
                    + "(\(config.maxToolIterations)) without a final answer."
            ))]
        )
        messages.append(closure)
        trimMessagesIfNeeded()
        continuation.yield(.messageStart(closure))
        continuation.yield(.messageEnd(closure))
        // swiftformat:disable:next redundantSelf
        agentLog.warning("Agent.run exhausted maxToolIterations (\(self.config.maxToolIterations))")
        finishRun(.maxIterations)
    }
}
