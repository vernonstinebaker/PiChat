import Foundation

/// Served-vs-requested model identity check. Proxies routinely strip or add
/// provider prefixes (`OpenCode Go/minimax-m3` served as `minimax-m3`), so
/// either string containing the other counts as the same model; only a
/// genuinely different model identity re-triggers format detection.
func isSameModelIdentity(_ served: String, requested: String) -> Bool {
    let servedLower = served.lowercased()
    let requestedLower = requested.lowercased()
    if servedLower == requestedLower {
        return true
    }
    return servedLower.contains(requestedLower) || requestedLower.contains(servedLower)
}

/// Provider-facing request assembled for one turn: prepared messages (meter
/// included when enabled), the tool schemas sent with them, and their
/// estimated token size.
struct ModelRequest {
    var messages: [Message]
    var toolDefs: [ToolDefinition]
    var predictedTokens: Int
}

struct AgentRunState {
    let abort: AbortSignal?
    let continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    let runStart = ContinuousClock().now
    var turnIndex = 0
    var format: ModelFormatConfig
    var loopTracker: ToolLoopTracker
    var didSendSoftHandoff = false
    var didRetryContextOverflow = false
    var streamAttempt = 0
    var promptTokens = 0
    var cachedTokens = 0
    var maxSchemas = 0
    var lastPromptTokens = 0
    var lastCachedTokens = 0
    var lastCompletionTokens = 0

    mutating func finishRun(_ kind: RunOutcome.Kind) {
        continuation.yield(.runEnd(RunOutcome(
            kind: kind,
            promptTokens: promptTokens,
            cachedTokens: cachedTokens,
            toolSchemaCount: maxSchemas
        )))
    }
}

extension Agent {
    /// Applies graduated loop detection to a turn's tool calls: warn-level
    /// repeats inject a one-shot steering message; veto-level repeats are
    /// refused with an explanatory tool result; a tripped breaker closes the
    /// run gracefully. Returns the calls still allowed to execute, or nil
    /// when the breaker ended the run.
    func applyLoopDetection(
        allToolCalls: [ToolCall],
        tracker: inout ToolLoopTracker,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) -> [ToolCall]? {
        let observations = tracker.observe(calls: allToolCalls)
        emitLoopWarnings(observations, tracker: &tracker, continuation: continuation)

        let vetoedKeys = Set(observations.filter { $0.level == .veto }.map(\.warningKey))
        let allowedCalls = allToolCalls.filter { !vetoedKeys.contains(ToolLoopTracker.warningKey(for: $0)) }
        let vetoedCalls = allToolCalls.filter { vetoedKeys.contains(ToolLoopTracker.warningKey(for: $0)) }
        var trippedBreaker = false
        for call in vetoedCalls {
            trippedBreaker = handleVetoedCall(
                call,
                observations: observations,
                tracker: &tracker,
                continuation: continuation
            ) || trippedBreaker
        }
        if trippedBreaker {
            emitLoopBreaker(allToolCalls: allToolCalls, continuation: continuation)
            return nil
        }
        return allowedCalls
    }

    private func emitLoopWarnings(
        _ observations: [ToolLoopObservation],
        tracker: inout ToolLoopTracker,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) {
        for observation in observations where observation.level == .warn {
            guard tracker.shouldEmitWarning(key: observation.warningKey, count: observation.count) else {
                continue
            }
            continuation.yield(.loopObservation(observation))
            let steeringText = "Note: The tool \"\(observation.tool)\" has now been called "
                + "\(observation.count) times with identical arguments and returned the same information. "
                + "Do not repeat it again. Use a different tool, different arguments, or reply "
                + "with what you already have."
            queue.pushSteering(Message(
                role: .user,
                content: [.text(TextContent(text: steeringText))]
            ))
            agentLog.warning(
                "Repeated tool call \(observation.tool) x\(observation.count); steering injected"
            )
        }
    }

    private func handleVetoedCall(
        _ call: ToolCall,
        observations: [ToolLoopObservation],
        tracker: inout ToolLoopTracker,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) -> Bool {
        let key = ToolLoopTracker.warningKey(for: call)
        let repeatCount = observations.first { $0.warningKey == key }?.count ?? 0
        let refusalReason = "this exact call was already made \(repeatCount) times"
        let refusedText = "Error: Tool call refused — \(refusalReason). Change approach: "
            + "use a different tool, different arguments, or produce your final answer."
        let refusedMessage = Message(
            role: .tool,
            content: [.text(TextContent(text: refusedText))],
            toolCallID: call.id,
            toolName: call.name
        )
        messages.append(refusedMessage)
        continuation.yield(.toolExecutionEnd(
            toolCallID: call.id,
            toolName: call.name,
            result: .failure(ToolError.executionFailed(
                ToolApprovalDenialError(reason: refusalReason)
            ))
        ))
        continuation.yield(.messageStart(refusedMessage))
        continuation.yield(.messageEnd(refusedMessage))
        if let veto = observations.first(where: { $0.level == .veto && $0.warningKey == key }) {
            continuation.yield(.loopObservation(veto))
        }
        if let breaker = tracker.recordVetoed(call) {
            continuation.yield(.loopObservation(breaker))
            return true
        }
        return false
    }

    private func emitLoopBreaker(
        allToolCalls: [ToolCall],
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) {
        let previousResults = recentToolResults(for: allToolCalls)
        let resultSummary = previousResults.isEmpty
            ? ""
            : "\n\nPrevious tool result:\n" + previousResults.joined(separator: "\n\n")
        let breakerText = "I already used that tool and did not get new information back. "
            + "I will stop here instead of repeating the same tool call."
            + resultSummary
        let breakerMessage = Message(
            role: .assistant,
            content: [.text(TextContent(text: breakerText))]
        )
        messages.append(breakerMessage)
        continuation.yield(.messageStart(breakerMessage))
        continuation.yield(.messageEnd(breakerMessage))
        agentLog.warning("Loop breaker tripped; ending run gracefully")
    }

    func checkSoftHandoff(
        turnIndex: Int,
        didSendSoftHandoff: Bool
    ) -> Bool {
        guard
            !didSendSoftHandoff,
            config.maxToolIterations >= config.softHandoffMinCap else
        {
            return didSendSoftHandoff
        }
        let threshold = Int(Double(config.maxToolIterations) * config.softHandoffThreshold)
        guard turnIndex >= threshold, turnIndex < config.maxToolIterations else {
            return didSendSoftHandoff
        }
        let text = "Note: You have used \(turnIndex) of "
            + "\(config.maxToolIterations) tool call turns.  "
            + "If you have enough information, please provide "
            + "your final answer now rather than making additional "
            + "tool calls."
        let handoff = Message(
            role: .user,
            content: [.text(TextContent(text: text))]
        )
        queue.pushSteering(handoff)
        return true
    }

    func prepareRequestMessages() -> [Message] {
        let providerMessages = messages.compactMap(\.removingActivityOnlyText)
        let needsSystemPrompt = !messages.contains(where: { $0.role == .system })
            && config.systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        if needsSystemPrompt, let systemPrompt = config.systemPrompt {
            var msgs = providerMessages
            msgs.insert(
                Message(role: .system, content: [.text(TextContent(text: systemPrompt))]),
                at: 0
            )
            return msgs
        }
        return providerMessages
    }

    func trimMessagesIfNeeded() {
        guard messages.count > MAX_AGENT_MESSAGES else { return }
        let excess = messages.count - MAX_AGENT_MESSAGES
        var removed = 0
        var index = 0
        while removed < excess, index < messages.count {
            if messages[index].role != .system {
                messages.remove(at: index)
                removed += 1
            } else {
                index += 1
            }
        }
    }

    func stripImagesFromHistory() {
        for index in messages.indices {
            var newContent: [MessageContent] = []
            var hadImage = false
            for block in messages[index].content {
                switch block {
                case .image:
                    hadImage = true
                case .text, .thinking, .toolCall:
                    newContent.append(block)
                }
            }
            if hadImage {
                let omitted = TextContent(text: "[Image attachment omitted: model does not support vision]")
                newContent.append(.text(omitted))
                messages[index].content = newContent
            }
        }
    }

    func executeTurnTools(
        allToolCalls: [ToolCall],
        allowedCalls: [ToolCall],
        run: inout AgentRunState
    ) async {
        let (contextCalls, executableCalls) = partitionContextCalls(allowedCalls)
        if !contextCalls.isEmpty {
            handleContextCalls(
                contextCalls,
                snapshot: ContextTurnSnapshot(
                    turnIndex: run.turnIndex,
                    elapsed: run.runStart.duration(to: ContinuousClock().now),
                    promptTokens: run.lastPromptTokens,
                    cachedTokens: run.lastCachedTokens,
                    completionTokens: run.lastCompletionTokens
                ),
                continuation: run.continuation
            )
        }
        await executeToolBatches(
            executableCalls,
            allToolCalls: allToolCalls,
            abort: run.abort,
            continuation: run.continuation
        )
        for call in allowedCalls {
            run.loopTracker.recordExecuted(call)
        }
        run.continuation.yield(.turnEnd(index: run.turnIndex))
    }

    func emitSteeringMessages(run: inout AgentRunState) {
        for msg in queue.popSteering() {
            messages.append(msg)
            run.continuation.yield(.messageStart(msg))
            run.continuation.yield(.messageEnd(msg))
        }
    }

    func emitMaxIterationsClosure(run: inout AgentRunState) {
        let closure = Message(
            role: .assistant,
            content: [.text(TextContent(
                text: "Stopped: reached the maximum number of tool-call turns "
                    + "(\(config.maxToolIterations)) without a final answer."
            ))]
        )
        messages.append(closure)
        trimMessagesIfNeeded()
        run.continuation.yield(.messageStart(closure))
        run.continuation.yield(.messageEnd(closure))
        // swiftformat:disable:next redundantSelf
        agentLog.warning("Agent.run exhausted maxToolIterations (\(self.config.maxToolIterations))")
        run.finishRun(.maxIterations)
    }
}

private extension Message {
    var removingActivityOnlyText: Message? {
        var copy = self
        copy.content = content.compactMap { block in
            switch block {
            case let .text(text) where text.textSignature == activityStreamOnlyTextSignature:
                nil
            case .text, .thinking, .toolCall, .image:
                block
            }
        }

        if copy.role == .assistant, copy.content.isEmpty {
            return nil
        }

        return copy
    }
}
