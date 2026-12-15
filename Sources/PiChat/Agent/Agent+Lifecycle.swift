import Foundation

public extension Agent {
    nonisolated func run(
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

    nonisolated func run(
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

    func waitUntilIdle() async {
        while isRunning {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @discardableResult
    func reset(messages: [Message] = []) -> Bool {
        guard !isRunning else {
            return false
        }
        self.messages = messages
        exposedMCPNames = []
        queue = MessageQueue(onOverflow: { agentLog.warning("\($0)") })
        return true
    }

    func applyConfig(_ config: AgentConfig) {
        self.config = config
    }

    func seedExposedMCPNames(_ names: [String]) {
        exposedMCPNames.formUnion(names.map { $0.lowercased() }.filter { $0.contains("__") })
    }
}

extension Agent {
    func _runWithContinuation(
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

    func _runMessagesWithContinuation(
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
}

extension Agent {
    func applyTextDelta(
        _ text: String,
        run: inout AgentRunState,
        turn: inout TurnStreamState
    ) {
        turn.recordTextChunk()
        appendTextDelta(text, to: &turn.assistantMessage.content)
        emitAssistantUpdate(run: &run, turn: &turn)
    }

    func applyThinkingDelta(
        _ thinking: String,
        run: inout AgentRunState,
        turn: inout TurnStreamState
    ) {
        turn.applyThinkingDelta(thinking)
        emitAssistantUpdate(run: &run, turn: &turn)
    }

    func applyToolCallDelta(_ delta: String, turn: inout TurnStreamState) {
        guard var last = turn.streamToolCalls.popLast() else { return }
        last.argumentsJSON += delta
        turn.streamToolCalls.append(last)
    }

    func applyUsage(
        _ usage: ChatUsage,
        request: ModelRequest,
        run: inout AgentRunState
    ) {
        let stamped = usage.stampingSchemaCount(request.toolDefs.count)
        run.promptTokens += stamped.promptTokens
        run.cachedTokens += stamped.cachedTokens
        run.maxSchemas = max(run.maxSchemas, stamped.toolSchemaCount)
        run.lastPromptTokens = stamped.promptTokens
        run.lastCachedTokens = stamped.cachedTokens
        run.lastCompletionTokens = stamped.completionTokens
        updateTokenCalibration(
            measured: usage.promptTokens,
            predicted: request.predictedTokens
        )
        run.continuation.yield(.usageUpdate(stamped))
    }

    func applyServedModel(_ served: String, run: inout AgentRunState) {
        let requestedModelID = provider.modelID
        guard !isSameModelIdentity(served, requested: requestedModelID) else { return }
        agentLog.warning(
            "Server served model \(served) but \(requestedModelID) was requested; re-detecting format config"
        )
        run.format = ModelFormatConfig.detect(for: served)
    }

    func finalizeTurnMessage(
        reason: FinishReason,
        run: inout AgentRunState,
        turn: inout TurnStreamState
    ) {
        turn.streamDone = true
        if reason == .toolCalls {
            finalizeToolCallContent(run: &run, turn: &turn)
        } else {
            normalizeTextToolCalls(in: &turn.assistantMessage.content)
            normalizeAssistantContent(&turn.assistantMessage.content)
        }
        guard !turn.assistantMessage.content.isEmpty else { return }
        messages.append(turn.assistantMessage)
        trimMessagesIfNeeded()
        emitCompletedMessage(turn.assistantMessage, run: &run, turn: &turn)
    }

    func finalizeToolCallContent(
        run: inout AgentRunState,
        turn: inout TurnStreamState
    ) {
        normalizeAssistantContent(&turn.assistantMessage.content)
        if let activityMessage = activityOnlyMessage(from: turn.assistantMessage) {
            messages.append(activityMessage)
            trimMessagesIfNeeded()
            emitCompletedMessage(activityMessage, run: &run, turn: &turn)
            removeTextBlocks(from: &turn.assistantMessage.content)
            turn.assistantMessage = Message(role: .assistant, content: turn.assistantMessage.content)
            turn.assistantMessageID = turn.assistantMessage.id
            turn.emittedAssistantStart = false
        } else {
            removeTextBlocks(from: &turn.assistantMessage.content)
        }
        appendToolCallBlocks(turn.streamToolCalls, to: &turn.assistantMessage.content)
    }

    func removeTextBlocks(from content: inout [MessageContent]) {
        content.removeAll { block in
            if case .text = block { return true }
            return false
        }
    }

    func emitCompletedMessage(
        _ message: Message,
        run: inout AgentRunState,
        turn: inout TurnStreamState
    ) {
        if turn.emittedAssistantStart {
            run.continuation.yield(.messageEnd(message))
        } else {
            run.continuation.yield(.messageStart(message))
            run.continuation.yield(.messageEnd(message))
        }
    }

    func persistPartialIfNeeded(
        run: inout AgentRunState,
        turn: inout TurnStreamState
    ) {
        guard turn.emittedAssistantStart, !turn.streamDone else { return }
        normalizeTextToolCalls(in: &turn.assistantMessage.content)
        normalizeAssistantContent(&turn.assistantMessage.content)
        messages.append(turn.assistantMessage)
        trimMessagesIfNeeded()
        run.continuation.yield(.messageEnd(turn.assistantMessage))
        turn.streamDone = true
    }

    func emitAssistantUpdate(
        run: inout AgentRunState,
        turn: inout TurnStreamState
    ) {
        guard !turn.assistantMessage.content.isEmpty else { return }
        let now = ContinuousClock().now
        if let last = turn.lastEmitTime, now - last < config.streamingBatchInterval {
            return
        }
        turn.lastEmitTime = now
        if turn.emittedAssistantStart {
            run.continuation.yield(.messageUpdate(turn.assistantMessage))
        } else {
            turn.emittedAssistantStart = true
            run.continuation.yield(.messageStart(turn.assistantMessage))
        }
    }

    func handleTerminalStreamFailure(
        _ error: Error,
        run: inout AgentRunState
    ) throws -> Bool {
        let errorText = error.localizedDescription
        if isVisionUnsupportedError(errorText) {
            let modelID = provider.modelID
            agentLog.info("Vision not supported for \(modelID); disabling and retrying")
            visionDisabledModels.insert(modelID)
            stripImagesFromHistory()
            trimMessagesIfNeeded()
            return true
        }
        run.finishRun(.error)
        throw PiChatError.wrapProviderError(error, providerName: provider.name)
    }

    func handleNoToolCalls(run: inout AgentRunState) -> Bool {
        let followUp = queue.popFollowUp()
        if followUp.isEmpty {
            run.finishRun(.completed)
            return false
        }
        for msg in followUp {
            messages.append(msg)
        }
        return true
    }

    func isStopRequested(_ abort: AbortSignal?) -> Bool {
        if let abort, abort.isAborted { return true }
        return Task.isCancelled
    }
}
