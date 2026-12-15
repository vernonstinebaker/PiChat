import Foundation

/// The model-facing `context` verb: inspect the context budget (`status`) or
/// drop older messages (`prune`). Parsed from the tool call's arguments.
public enum ContextCommand: Sendable, Equatable {
    case status
    case prune(keepRecent: Int)
    case invalid(String)

    public static let defaultKeepRecent = 20
    public static let keepRecentRange = 8 ... 200

    public static func parse(_ argumentsJSON: String) -> ContextCommand {
        guard
            let data = argumentsJSON.data(using: .utf8),
            let object = try? JSONDecoder().decode([String: JSONValue].self, from: data) else
        {
            return .invalid("arguments must be a JSON object")
        }
        guard let actionValue = object["action"] else {
            return .invalid("missing required \"action\"")
        }
        guard case let .string(action) = actionValue else {
            return .invalid("\"action\" must be a string")
        }
        if action == "status" {
            return .status
        }
        if action == "prune" {
            guard let keepRecentValue = object["keepRecent"] else {
                return .prune(keepRecent: defaultKeepRecent)
            }
            guard case let .int(raw) = keepRecentValue else {
                return .invalid("\"keepRecent\" must be an integer")
            }
            return .prune(keepRecent: min(keepRecentRange.upperBound, max(keepRecentRange.lowerBound, raw)))
        }
        return .invalid("unknown action \"\(action)\"")
    }
}

/// Context surgery that mirrors the compactor's invariants: the system prefix
/// is preserved, the current turn is protected, and an assistant tool-call
/// message never loses its tool results.
public enum ContextEditor {
    public struct PruneResult: Sendable, Equatable {
        public let messages: [Message]
        public let removedCount: Int

        public var changed: Bool {
            removedCount > 0
        }
    }

    public static let summaryPrefix = "[Context pruned by the model"

    public static func prune(_ messages: [Message], keepRecent: Int) -> PruneResult {
        let keep = min(
            ContextCommand.keepRecentRange.upperBound,
            max(ContextCommand.keepRecentRange.lowerBound, keepRecent)
        )
        let prefixCount = messages.first?.role == .system ? 1 : 0
        guard messages.count > prefixCount + 1 else {
            return PruneResult(messages: messages, removedCount: 0)
        }

        // The current turn starts at the last user message. When there is none,
        // nothing is protected beyond the system prefix.
        let protectedStart = messages.lastIndex { $0.role == .user } ?? messages.count
        let split = pairSafeSplitIndex(
            messages: messages,
            splitIndex: min(protectedStart, max(prefixCount, messages.count - keep)),
            prefixCount: prefixCount
        )
        guard split > prefixCount else {
            return PruneResult(messages: messages, removedCount: 0)
        }

        let removedCount = split - prefixCount
        var result = Array(messages.prefix(prefixCount))
        result.append(Message(
            role: .user,
            content: [.text(TextContent(text: summaryText(removedCount: removedCount)))]
        ))
        result.append(contentsOf: messages[split...])
        return PruneResult(messages: result, removedCount: removedCount)
    }

    private static func summaryText(removedCount: Int) -> String {
        "\(summaryPrefix): \(removedCount) older messages removed. "
            + "Re-read a file or re-run a command if you need the details.]"
    }
}

public let contextToolDefinition = ToolDefinition(
    name: "context",
    description: "Inspect or edit your own context. action=status reports the context budget. "
        +
        "action=prune removes older messages you no longer need and keeps the most recent ones.",
    inputSchema: [
        "type": "object",
        "properties": .object([
            "action": .object([
                "type": "string",
                "enum": .array([.string("status"), .string("prune")])
            ]),
            "keepRecent": .object([
                "type": "integer",
                "description": "For prune: messages to keep. Default 20, clamped 8...200."
            ])
        ]),
        "required": .array([.string("action")])
    ]
)

// MARK: - Agent interception

/// Per-turn numbers the context status line reports.
struct ContextTurnSnapshot: Sendable {
    var turnIndex: Int
    var elapsed: Duration
    var promptTokens: Int
    var cachedTokens: Int
    var completionTokens: Int
}

extension Agent {
    /// Splits a turn's calls into the context verb, which edits the agent's own
    /// context in-loop, and everything the scheduler should execute.
    func partitionContextCalls(_ calls: [ToolCall]) -> (context: [ToolCall], executable: [ToolCall]) {
        guard config.contextToolEnabled else { return ([], calls) }
        var contextCalls: [ToolCall] = []
        var executableCalls: [ToolCall] = []
        for call in calls {
            if call.name == contextToolDefinition.name {
                contextCalls.append(call)
            } else {
                executableCalls.append(call)
            }
        }
        return (contextCalls, executableCalls)
    }

    func handleContextCalls(
        _ calls: [ToolCall],
        snapshot: ContextTurnSnapshot,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) {
        for call in calls {
            continuation.yield(.toolExecutionStart(toolCallID: call.id, toolName: call.name))

            var pruned = false
            let text: String
            switch ContextCommand.parse(call.argumentsJSON) {
            case .status:
                text = contextStatusText(snapshot)
            case let .prune(keepRecent):
                let result = ContextEditor.prune(messages, keepRecent: keepRecent)
                pruned = result.changed
                if pruned {
                    messages = result.messages
                    text = "Pruned \(result.removedCount) older messages; \(messages.count) remain."
                } else {
                    text = "Nothing to prune: no older messages beyond the protected window."
                }
            case let .invalid(reason):
                text = "Error: \(reason). Use action \"status\" or \"prune\" (keepRecent 8...200)."
            }

            let resultMessage = Message(
                role: .tool,
                content: [.text(TextContent(text: text))],
                toolCallID: call.id,
                toolName: call.name
            )
            messages.append(resultMessage)
            continuation.yield(.toolExecutionEnd(
                toolCallID: call.id,
                toolName: call.name,
                result: .success(text)
            ))
            continuation.yield(.messageStart(resultMessage))
            continuation.yield(.messageEnd(resultMessage))
            // After the result is appended, so the UI snapshot matches the
            // model-facing array exactly (same contract as compaction).
            if pruned {
                continuation.yield(.messagesReplaced(messages))
            }
        }
    }

    /// The phase-39 meter plus the two numbers the model needs to decide
    /// whether to prune.
    func contextStatusText(_ snapshot: ContextTurnSnapshot) -> String {
        let requestMessages = prepareRequestMessages()
        let toolDefs = filteredToolDefinitions(for: requestMessages)
        let meter = ContextMeter(
            contextTokens: predictedRequestTokens(requestMessages, toolCount: toolDefs.count),
            contextWindow: effectiveContextWindow,
            compactionEnabled: config.compactionEnabled,
            triggerFraction: config.compactionTriggerFraction,
            promptTokens: snapshot.promptTokens,
            cachedTokens: snapshot.cachedTokens,
            completionTokens: snapshot.completionTokens,
            toolSchemaCount: toolDefs.count,
            turnIndex: snapshot.turnIndex,
            elapsed: snapshot.elapsed,
            detail: config.meterDetail
        )
        let threshold = SessionCompactor(
            contextWindow: effectiveContextWindow,
            triggerFraction: config.compactionTriggerFraction,
            fallbackThreshold: config.compactionTokenThreshold
        ).tokenThreshold
        return meter.rendered()
            + "\nContext: \(messages.count) messages · compaction threshold "
            + "\(ContextMeter.compactNumber(threshold)) tokens"
    }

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
}
