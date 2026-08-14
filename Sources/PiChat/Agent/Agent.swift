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
    private var isRunning = false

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

    /// Sync config from the ViewModel before each send so settings
    /// (temperature, maxTokens, systemPrompt) take effect on the next run.
    public func applyConfig(_ config: AgentConfig) {
        self.config = config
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

    private func _runWithContinuation(
        input: String,
        abort: AbortSignal?,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async {
        guard !isRunning else {
            continuation.yield(.error("Agent is already running"))
            continuation.finish()
            return
        }
        isRunning = true
        defer { isRunning = false }

        let userMessage = Message(
            role: .user,
            content: [.text(TextContent(text: input))]
        )
        messages.append(userMessage)
        continuation.yield(.agentStart)
        continuation.yield(.messageStart(userMessage))
        continuation.yield(.messageEnd(userMessage))

        do {
            try await runLoop(abort: abort, continuation: continuation)
            continuation.yield(.agentEnd)
        } catch let error as PiChatError {
            continuation.yield(.error(error.localizedDescription))
        } catch {
            let wrapped = PiChatError.wrapProviderError(error, providerName: provider.name)
            continuation.yield(.error(wrapped.localizedDescription))
        }
    }

    private func _runMessagesWithContinuation(
        messages inputMessages: [Message],
        abort: AbortSignal?,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async {
        guard !isRunning else {
            continuation.yield(.error("Agent is already running"))
            continuation.finish()
            return
        }
        isRunning = true
        defer { isRunning = false }

        for msg in inputMessages {
            messages.append(msg)
            continuation.yield(.messageStart(msg))
            continuation.yield(.messageEnd(msg))
        }
        continuation.yield(.agentStart)
        do {
            try await runLoop(abort: abort, continuation: continuation)
            continuation.yield(.agentEnd)
        } catch let error as PiChatError {
            continuation.yield(.error(error.localizedDescription))
        } catch {
            let wrapped = PiChatError.wrapProviderError(error, providerName: provider.name)
            continuation.yield(.error(wrapped.localizedDescription))
        }
    }

    private func runLoop(
        abort: AbortSignal?,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async throws {
        trimMessagesIfNeeded()
        if config.compactionEnabled {
            let compactor = SessionCompactor(
                contextWindow: config.contextWindow,
                triggerFraction: config.compactionTriggerFraction,
                fallbackThreshold: config.compactionTokenThreshold
            )
            let summarizer = SessionSummarizer(provider: provider)
            if
                let compacted = await compactor.compactIfNeeded(messages, summarize: { slice in
                    await summarizer.summarize(slice)
                })
            {
                // swiftformat:disable:next redundantSelf
                agentLog.info("Compacted session from \(self.messages.count) to \(compacted.count) messages")
                messages = compacted
            }
        }
        var turnIndex = 0
        let format = ModelFormatConfig.detect(for: provider.modelID)
        var previousToolCallSignature: [String]?
        var didSendSoftHandoff = false

        while turnIndex < config.maxToolIterations {
            if let abort, abort.isAborted {
                agentLog.debug("Agent.run loop exiting: abort signal set at turn start")
                return
            }
            if Task.isCancelled {
                agentLog.debug("Agent.run loop exiting: Task.isCancelled at turn start")
                return
            }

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

            let streamRetryPolicy = config.streamRetryPolicy
            var streamAttempt = 0

            // Transient mid-stream failures resume here: the partial assistant
            // message is discarded (same stable ID, so the UI replaces it) and
            // the request re-streams with identical context. No user-turn
            // replay and no tool re-execution occurs on resume.
            streamLoop: while true {
                streamAttempt += 1
                assistantMessage = Message(id: assistantMessageID, role: .assistant, content: [])
                streamToolCalls = []
                streamError = nil
                streamDone = false
                isInverted = false
                textChunksBeforeThinking = 0
                lastEmitTime = nil

                let requestMessages = prepareRequestMessages()
                let toolDefs = filteredToolDefinitions(for: requestMessages)
                let stream = provider.stream(
                    model: provider.modelID,
                    messages: requestMessages,
                    tools: toolDefs,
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
                            return
                        }
                        if Task.isCancelled {
                            agentLog.debug("Agent.run stream exiting: Task.isCancelled")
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
                            continuation.yield(.usageUpdate(usage))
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
                                    return
                                }
                                if Task.isCancelled {
                                    return
                                }
                                continue streamLoop
                            }
                            streamError = error
                            continuation.yield(.error(error.localizedDescription))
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
                            return
                        }
                        if Task.isCancelled {
                            return
                        }
                        continue streamLoop
                    }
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
                throw PiChatError.wrapProviderError(error, providerName: provider.name)
            }

            // If the stream ended without a .done event but we have partial
            // content, preserve it so the user/session retains what was streamed.
            if !streamDone, emittedAssistantStart {
                normalizeTextToolCalls(in: &assistantMessage.content)
                normalizeAssistantContent(&assistantMessage.content)
                messages.append(assistantMessage)
                trimMessagesIfNeeded()
                continuation.yield(.messageEnd(assistantMessage))
            }

            let allToolCalls = parseToolCalls(streamToolCalls, assistantMessageID: assistantMessageID)
            if allToolCalls.isEmpty {
                previousToolCallSignature = nil
                let followUp = queue.popFollowUp()
                if followUp.isEmpty {
                    return
                }
                for msg in followUp {
                    messages.append(msg)
                }
                continue
            }

            let currentToolCallSignature = allToolCalls.map {
                "\($0.name)\u{001F}\($0.argumentsJSON)"
            }
            if currentToolCallSignature == previousToolCallSignature {
                let previousResults = recentToolResults(for: allToolCalls)
                let resultSummary = previousResults.isEmpty
                    ? ""
                    : "\n\nPrevious tool result:\n" + previousResults.joined(separator: "\n\n")
                let duplicateToolCallText = "I already used that tool and did not get new information back. "
                    + "I will stop here instead of repeating the same tool call."
                    + resultSummary
                let duplicateToolCallMessage = Message(
                    role: .assistant,
                    content: [
                        .text(TextContent(
                            text: duplicateToolCallText
                        ))
                    ]
                )
                messages.append(duplicateToolCallMessage)
                continuation.yield(.messageStart(duplicateToolCallMessage))
                continuation.yield(.messageEnd(duplicateToolCallMessage))
                return
            }
            previousToolCallSignature = currentToolCallSignature

            let scheduler = ToolScheduler()
            let batches = scheduler.planBatches(allToolCalls)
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
    }

    private func normalizeTextToolCalls(in content: inout [MessageContent]) {
        var normalizedContent: [MessageContent] = []
        var extractedToolCalls: [ToolCallBlock] = []
        var didSanitizeMarkup = false

        for block in content {
            guard case let .text(text) = block else {
                normalizedContent.append(block)
                continue
            }

            let parsed = ToolCallParser.extract(from: text.text)
            let containsToolMarkup = ToolCallParser.containsToolMarkup(text.text)
            let stripped = ToolCallParser.stripToolCalls(from: text.text)
            let sanitized = containsToolMarkup && ToolCallParser.containsToolMarkup(stripped)
                ? stripOrphanToolMarkup(from: stripped)
                : stripped

            if parsed.isEmpty {
                if containsToolMarkup {
                    didSanitizeMarkup = true
                    if !sanitized.isEmpty {
                        normalizedContent.append(.text(TextContent(text: sanitized, textSignature: text.textSignature)))
                    }
                    continue
                }
                normalizedContent.append(block)
                continue
            }

            extractedToolCalls.append(contentsOf: parsed.map {
                ToolCallBlock(id: $0.id, name: $0.name, arguments: parseArgumentsJSON($0.argumentsJSON))
            })

            if !sanitized.isEmpty {
                if sanitized != text.text {
                    didSanitizeMarkup = true
                }
                normalizedContent.append(.text(TextContent(text: sanitized, textSignature: text.textSignature)))
            }
        }

        if !extractedToolCalls.isEmpty {
            normalizedContent.removeAll { block in
                if case .toolCall = block {
                    return true
                }
                return false
            }
            normalizedContent.append(contentsOf: extractedToolCalls.map(MessageContent.toolCall))
            content = normalizedContent
        } else if didSanitizeMarkup {
            content = normalizedContent
        }
    }
}

private func stripOrphanToolMarkup(from text: String) -> String {
    let markers = [
        "<tool_calls>",
        "</tool_calls>",
        "<tool_call>",
        "</tool_call>",
        "<|function_call|>",
        "<|/function_call|>",
        "<tool>",
        "</tool>",
        "<arg_key>",
        "</arg_key>",
        "<arg_value>",
        "</arg_value>"
    ]

    guard let firstMarker = markers.compactMap({ text.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) else {
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    return String(text[..<firstMarker.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
}

private func invertChannels(thinkingText: String, in content: inout [MessageContent]) {
    // Swap channels: accumulated .text blocks become .thinking; thinkingText becomes .text.
    let accumulatedText = content.compactMap { block -> String? in
        if case let .text(t) = block {
            return t.text
        }
        return nil
    }.joined()
    content.removeAll { block in
        if case .text = block {
            return true
        }
        return false
    }
    if !accumulatedText.isEmpty {
        content.insert(.thinking(ThinkingContent(thinking: accumulatedText)), at: 0)
    }
    if !thinkingText.isEmpty {
        content.append(.text(TextContent(text: thinkingText)))
    }
}

private func appendTextDelta(_ text: String, to content: inout [MessageContent]) {
    guard !text.isEmpty else { return }
    if
        let lastIndex = content.indices.last,
        case let .text(existing) = content[lastIndex]
    {
        content[lastIndex] = .text(TextContent(text: existing.text + text, textSignature: existing.textSignature))
        return
    }
    content.append(.text(TextContent(text: text)))
}

private func appendThinkingDelta(_ thinking: String, to content: inout [MessageContent]) {
    guard !thinking.isEmpty else { return }
    if
        let thinkingIndex = content.firstIndex(where: {
            if case .thinking = $0 {
                return true
            }
            return false
        }), case let .thinking(existing) = content[thinkingIndex]
    {
        content[thinkingIndex] = .thinking(ThinkingContent(
            thinking: existing.thinking + thinking,
            signature: existing.signature
        ))
        return
    }
    content.insert(.thinking(ThinkingContent(thinking: thinking)), at: 0)
}

private func activityOnlyMessage(from message: Message) -> Message? {
    let activityContent = message.content.compactMap { block -> MessageContent? in
        guard case let .text(text) = block else { return nil }
        let trimmed = text.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return .text(TextContent(
            text: text.text,
            textSignature: activityStreamOnlyTextSignature
        ))
    }

    guard !activityContent.isEmpty else { return nil }

    return Message(
        id: message.id,
        role: .assistant,
        content: activityContent,
        createdAt: message.createdAt
    )
}

private func appendToolCallBlocks(_ calls: [StreamToolCall], to content: inout [MessageContent]) {
    let validCalls = calls.filter(\.hasValidIdentity)
    guard !validCalls.isEmpty else { return }
    content.removeAll { block in
        if case .toolCall = block {
            return true
        }
        return false
    }
    content.append(contentsOf: validCalls.map { tc in
        .toolCall(ToolCallBlock(
            id: tc.id,
            name: tc.name,
            arguments: parseArgumentsJSON(tc.argumentsJSON)
        ))
    })
}

private func normalizeAssistantContent(_ content: inout [MessageContent]) {
    let existingThinking = content.compactMap { block -> String? in
        if case let .thinking(value) = block {
            return value.thinking
        }
        return nil
    }.joined(separator: "")
    let text = content.compactMap { block -> String? in
        if case let .text(value) = block {
            return value.text
        }
        return nil
    }.joined(separator: "")

    if !existingThinking.isEmpty, text.isEmpty {
        let extracted = extractStructuredFallback(from: existingThinking)
        guard extracted.hasThinking, !extracted.mainContent.isEmpty else { return }

        let trailingBlocks = content.filter { block in
            switch block {
            case .text, .thinking:
                false
            default:
                true
            }
        }

        content = [.thinking(ThinkingContent(thinking: extracted.thinking))]
        content.append(.text(TextContent(text: extracted.mainContent)))
        content.append(contentsOf: trailingBlocks)
        return
    }

    guard
        !content.contains(where: {
            if case .thinking = $0 {
                return true
            }
            return false
        }) else
    {
        return
    }

    let extracted = ThinkingContentExtractor.extract(from: text)
    guard extracted.hasThinking else { return }

    let trailingBlocks = content.filter { block in
        switch block {
        case .text, .thinking:
            false
        default:
            true
        }
    }

    var normalized: [MessageContent] = [.thinking(ThinkingContent(thinking: extracted.thinking))]
    if !extracted.mainContent.isEmpty {
        normalized.append(.text(TextContent(text: extracted.mainContent)))
    }
    normalized.append(contentsOf: trailingBlocks)
    content = normalized
}

private func extractStructuredFallback(from reasoning: String) -> ThinkingContentExtractor.Result {
    if let heuristic = heuristicThinkingExtract(from: reasoning) {
        return heuristic
    }

    let extracted = ThinkingContentExtractor.extract(from: reasoning)
    if extracted.hasThinking || !extracted.mainContent.isEmpty {
        return extracted
    }

    return ThinkingContentExtractor.Result(thinking: "", mainContent: reasoning, hasThinking: false)
}

private func heuristicThinkingExtract(from content: String) -> ThinkingContentExtractor.Result? {
    let lines = content.components(separatedBy: "\n")
    guard lines.count > 3 else { return nil }

    let firstLines = lines.prefix(5).joined(separator: "\n").lowercased()
    let thinkingStarters = [
        "thinking process:",
        "let me think",
        "step-by-step",
        "1.  **analyze",
        "1.  *analyze",
        "1. analyze"
    ]
    guard thinkingStarters.contains(where: { firstLines.contains($0) }) else {
        return nil
    }

    let strongAnswerMarkers = [
        "the answer is ",
        "the answer: ",
        "the answer should be ",
        "the result is ",
        "so, the answer",
        "therefore, the answer",
        "in conclusion,",
        "final answer",
        "**answer:**",
        "**answer is**"
    ]

    for i in stride(from: lines.count - 1, through: 0, by: -1) {
        let line = lines[i].trimmingCharacters(in: .whitespaces)
        let lower = line.lowercased()
        if
            lower.hasPrefix("1.") || lower.hasPrefix("2.") || lower.hasPrefix("3.") || lower.hasPrefix("4.") || lower
                .hasPrefix("5.")
        {
            continue
        }
        if strongAnswerMarkers.contains(where: { lower.contains($0) }) {
            let thinking = lines[0 ..< i].joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let main = lines[i...].joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !main.isEmpty {
                return ThinkingContentExtractor.Result(thinking: thinking, mainContent: main, hasThinking: true)
            }
        }
    }

    return nil
}
