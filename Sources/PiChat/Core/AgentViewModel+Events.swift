import Foundation

extension AgentViewModel {
    func handleEvent(_ event: AgentEvent) {
        switch event {
        case .messageStart, .messageUpdate, .messageEnd:
            handleMessageEvent(event)
        case .toolExecutionStart, .toolProgress, .toolExecutionEnd:
            handleToolEvent(event)
        case .agentStart, .agentEnd, .turnStart, .turnEnd:
            handleLifecycleEvent(event)
        case .usageUpdate, .loopObservation, .runEnd, .contextWindowLearned:
            handleRunEvent(event)
        case let .error(message):
            setRunPhase(.failed(message))
        case let .messagesReplaced(replaced):
            handleMessagesReplaced(replaced)
        }
    }

    private func handleMessageEvent(_ event: AgentEvent) {
        if case let .messageStart(message) = event {
            handleMessageStart(message)
        } else if case let .messageUpdate(message) = event {
            handleMessageUpdate(message)
        } else if case let .messageEnd(message) = event {
            handleMessageEnd(message)
        }
    }

    private func handleMessageStart(_ message: Message) {
        messages.append(message)
        contextSnapshot.append(message)
        if message.role == .assistant {
            updateStreamingSnapshot { $0.messageID = message.id }
        }
        updateStreamingState(from: message)
        refreshContextTokensUsed()
    }

    private func handleMessageUpdate(_ message: Message) {
        replaceMessage(message)
        updateStreamingState(from: message)
    }

    private func handleMessageEnd(_ message: Message) {
        replaceMessage(message)
        if let snapIndex = contextSnapshot.firstIndex(where: { $0.id == message.id }) {
            contextSnapshot[snapIndex] = message
        }
        if message.role == .assistant {
            updateStreamingSnapshot { snapshot in
                snapshot.messageID = nil
                snapshot.reasoning = ""
                snapshot.response = ""
            }
        }
        refreshContextTokensUsed()
    }

    private func replaceMessage(_ message: Message) {
        for (index, existing) in messages.enumerated() where existing.id == message.id {
            messages[index] = message
            break
        }
    }

    private func updateStreamingState(from message: Message) {
        guard message.role == .assistant else { return }
        let newReasoning = message.content.compactMap { block -> String? in
            if case let .thinking(content) = block {
                return content.thinking
            }
            return nil
        }.joined(separator: "")
        let newResponse = message.content.compactMap { block -> String? in
            if case let .text(content) = block {
                return content.text
            }
            return nil
        }.joined(separator: "")
        updateStreamingSnapshot { snapshot in
            snapshot.reasoning = newReasoning
            snapshot.response = newResponse
        }
    }

    private func handleToolEvent(_ event: AgentEvent) {
        if case let .toolExecutionStart(_, name) = event {
            updateStreamingSnapshot { $0.activeToolName = name }
        } else if case let .toolExecutionEnd(_, name, _) = event {
            handleToolExecutionEnd(name)
        }
    }

    private func handleToolExecutionEnd(_ name: String) {
        updateStreamingSnapshot { $0.activeToolName = nil }
        toolCallCountSinceLastSave += 1
        let isCriticalTool = ["write", "edit", "shell"].contains(name)
        if isCriticalTool || toolCallCountSinceLastSave >= 5 {
            toolCallCountSinceLastSave = 0
            onIntermediateSave?(self)
        }
    }

    private func handleLifecycleEvent(_ event: AgentEvent) {
        if case .agentStart = event {
            recentLoopObservations = []
        } else if case .turnStart = event {
            refreshContextTokensUsed()
        }
    }

    private func handleRunEvent(_ event: AgentEvent) {
        if case let .usageUpdate(usage) = event {
            handleUsageUpdate(usage)
        } else if case let .loopObservation(observation) = event {
            recentLoopObservations.append(observation)
        } else if case let .runEnd(outcome) = event {
            handleRunEnd(outcome)
        } else if case let .contextWindowLearned(limit) = event {
            learnedContextWindow = limit
        }
    }

    private func handleUsageUpdate(_ usage: ChatUsage) {
        lastUsage = usage
        sessionPromptTokens += usage.promptTokens
        sessionCachedTokens += usage.cachedTokens
        lastToolSchemaCount = usage.toolSchemaCount
    }

    private func handleRunEnd(_ outcome: RunOutcome) {
        lastRunOutcome = outcome
        switch outcome.kind {
        case .maxIterations, .loopBreaker, .error:
            wastedPromptTokens += outcome.promptTokens
        case .completed, .aborted:
            break
        }
    }

    private func handleMessagesReplaced(_ replaced: [Message]) {
        contextSnapshot = replaced
        refreshContextTokensUsed()
    }
}
