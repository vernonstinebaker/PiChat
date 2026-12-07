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

extension Agent {
    /// Per-turn compaction check. Runs between turns (never mid-stream):
    /// when the estimated prompt plus the maxTokens reserve crosses
    /// `triggerFraction × contextWindow`, the oldest messages are folded into
    /// a summary so the next request fits instead of 400ing.
    func compactContextIfNeeded(
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation? = nil
    ) async {
        guard config.compactionEnabled else { return }
        await performCompaction(force: false, continuation: continuation)
    }

    /// User-initiated compaction (`/compress`): folds older messages into a
    /// summary regardless of the threshold and regardless of the
    /// auto-compaction setting. Returns false when there was nothing to
    /// compact.
    @discardableResult
    public func compactNow() async -> Bool {
        await performCompaction(force: true, continuation: nil)
    }

    @discardableResult
    private func performCompaction(
        force: Bool,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation?
    ) async -> Bool {
        let compactor = SessionCompactor(
            contextWindow: effectiveContextWindow,
            triggerFraction: config.compactionTriggerFraction,
            fallbackThreshold: config.compactionTokenThreshold,
            reserveTokens: config.maxTokens ?? 0,
            requestOverheadTokens: compactionOverheadTokens(),
            calibrationFactor: tokenCalibration
        )
        let summarizer = SessionSummarizer(provider: provider)
        let compacted: [Message]? = if force {
            await compactor.compactAlways(messages, summarize: { slice in
                await summarizer.summarize(slice)
            })
        } else {
            await compactor.compactIfNeeded(messages, summarize: { slice in
                await summarizer.summarize(slice)
            })
        }
        guard let compacted else { return false }
        // swiftformat:disable:next redundantSelf
        agentLog.info("Compacted session from \(self.messages.count) to \(compacted.count) messages")
        messages = compacted
        if let continuation {
            continuation.yield(.messagesReplaced(compacted))
        }
        return true
    }

    /// Estimated tokens of a full request: every message block plus the
    /// injected system prompt, serialized tool schemas, and framing.
    func predictedRequestTokens(_ messages: [Message], toolCount: Int) -> Int {
        let messageTokens = messages.reduce(0) { $0 + $1.estimatedTokens }
        return messageTokens + requestOverheadTokens(toolCount: toolCount)
    }

    /// Request as sent to the provider: prepared history plus, when enabled,
    /// the model-facing meter as the final message. The meter never enters
    /// `messages`.
    func requestWithMeter(
        turnIndex: Int,
        elapsed: Duration,
        promptTokens: Int,
        cachedTokens: Int,
        completionTokens: Int
    ) -> ModelRequest {
        let requestMessages = prepareRequestMessages()
        let toolDefs = filteredToolDefinitions(for: requestMessages)
        let meter = ContextMeter(
            contextTokens: predictedRequestTokens(requestMessages, toolCount: toolDefs.count),
            contextWindow: effectiveContextWindow,
            compactionEnabled: config.compactionEnabled,
            triggerFraction: config.compactionTriggerFraction,
            promptTokens: promptTokens,
            cachedTokens: cachedTokens,
            completionTokens: completionTokens,
            toolSchemaCount: toolDefs.count,
            turnIndex: turnIndex,
            elapsed: elapsed,
            detail: config.meterDetail
        )
        let sentMessages = config.meterEnabled ? requestMessages + [meter.message()] : requestMessages
        return ModelRequest(
            messages: sentMessages,
            toolDefs: toolDefs,
            predictedTokens: predictedRequestTokens(sentMessages, toolCount: toolDefs.count)
        )
    }

    /// Fixed per-request overhead not present in any message: the system
    /// prompt (injected by `prepareRequestMessages` when no system message
    /// exists), tool schemas, and role/framing tokens.
    func requestOverheadTokens(toolCount: Int? = nil) -> Int {
        let systemPromptTokens = messages.contains(where: { $0.role == .system })
            ? 0
            : estimateTokens(config.systemPrompt ?? "")
        let schemas = toolCount ?? lastRequestSchemaCount
        return systemPromptTokens + schemas * estimatedSchemaOverheadTokens + 32
    }

    /// Per-request overhead as the compactor must count it. Compaction decides
    /// on `messages`, which never contain the meter, so the meter's share is
    /// reserved here instead.
    func compactionOverheadTokens() -> Int {
        requestOverheadTokens() + (config.meterEnabled ? ContextMeter.reserveTokens : 0)
    }

    /// Estimated tokens of the next request against the current history and
    /// the last request's schema count. The UI badge uses this so it agrees
    /// with the compactor instead of counting visible text alone.
    func estimatedRequestTokens() -> Int {
        let messageTokens = messages.reduce(0) { $0 + $1.estimatedTokens }
        return messageTokens + compactionOverheadTokens()
    }

    /// Nudges the estimator multiplier toward the provider's real tokenizer.
    /// EMA-weighted so one odd response cannot swing it; clamped so a bad
    /// report cannot paralyze (or unleash) compaction.
    func updateTokenCalibration(measured: Int, predicted: Int) {
        guard measured > 0, predicted > 0 else { return }
        let observed = Double(measured) / Double(predicted)
        tokenCalibration = min(3.0, max(0.5, 0.5 * tokenCalibration + 0.5 * observed))
    }

    /// Pre-flight guarantee that the request fits: after compaction, when the
    /// calibrated estimate still exceeds the window (minus the output
    /// reserve and headroom), degrade the model-facing context. Compaction
    /// folds history but preserves the recent tail verbatim; only eliding or
    /// truncating can bound a tail that is itself oversized.
    func clampContextIfNeeded(
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation?
    ) async {
        guard let window = effectiveContextWindow, window > 0 else { return }
        let headroom = max(256, window / 20)
        let budget = window - (config.maxTokens ?? 0) - headroom
        guard budget > 0 else { return }
        let rawBudget = Int((Double(budget) / tokenCalibration).rounded(.down))
        let rawTokens = predictedRequestTokens(messages, toolCount: lastRequestSchemaCount)
        guard rawTokens > rawBudget else { return }
        let clamped = ContextClamp.clamped(messages, toBudget: rawBudget)
        guard clamped != messages else { return }
        agentLog.info(
            "Clamped request context from \(rawTokens) to ≤\(rawBudget) estimated tokens"
        )
        messages = clamped
        if let continuation {
            continuation.yield(.messagesReplaced(clamped))
        }
    }

    /// Adopts a server-reported context limit, shrinks the request context as
    /// far as it will go, and lets the caller retry once. Called after the
    /// server has already rejected the oversized request.
    func recoverFromContextOverflow(
        limit: Int,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async {
        agentLog.info("Server reported a \(limit)-token context limit; adopting and retrying")
        learnedContextWindow = limit
        continuation.yield(.contextWindowLearned(limit))
        await performCompaction(force: true, continuation: continuation)
        await clampContextIfNeeded(continuation: continuation)
    }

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

        let vetoedKeys = Set(
            observations
                .filter { $0.level == .veto }
                .map(\.warningKey)
        )
        let allowedCalls = allToolCalls.filter { !vetoedKeys.contains(ToolLoopTracker.warningKey(for: $0)) }
        let vetoedCalls = allToolCalls.filter { vetoedKeys.contains(ToolLoopTracker.warningKey(for: $0)) }

        var trippedBreaker = false
        for call in vetoedCalls {
            let repeatCount = observations
                .first { $0.warningKey == ToolLoopTracker.warningKey(for: call) }?
                .count ?? 0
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
            if
                let veto = observations.first(where: {
                    $0.level == .veto && $0.warningKey == ToolLoopTracker.warningKey(for: call)
                })
            {
                continuation.yield(.loopObservation(veto))
            }

            if let breaker = tracker.recordVetoed(call) {
                continuation.yield(.loopObservation(breaker))
                trippedBreaker = true
            }
        }

        if trippedBreaker {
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
            return nil
        }

        return allowedCalls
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
}

private extension Message {
    var removingActivityOnlyText: Message? {
        var copy = self
        copy.content = content.compactMap { block in
            switch block {
            case let .text(text) where text.textSignature == activityStreamOnlyTextSignature:
                nil
            default:
                block
            }
        }

        if copy.role == .assistant, copy.content.isEmpty {
            return nil
        }

        return copy
    }
}
