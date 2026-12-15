import Foundation

public extension AgentViewModel {
    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed.lowercased() == "/compress" {
            compressNow()
            return
        }
        guard !isStreaming || abortSignal.isAborted else { return }
        let previousMessageID = streamingMessageID
        setRunPhase(.streaming(StreamingSnapshot(messageID: previousMessageID)))
        abortSignal = AbortSignal()
        currentRunID = UUID()
        let runID = currentRunID
        let previousRun = streamTask
        agentLog.debug("AgentViewModel.send starting new run")
        streamTask = Task { [weak self] in
            await self?.runStream(input: trimmed, runID: runID, previousRun: previousRun)
        }
    }

    func stop() {
        agentLog.debug("AgentViewModel.stop called – abortSignal.abort + streamTask.cancel")
        abortSignal.abort()
        streamTask?.cancel()
        updateStreamingSnapshot { $0.messageID = nil }
    }

    func dismissError() {
        if case .failed = runPhase {
            setRunPhase(.idle)
        }
    }

    func clear() {
        stop()
        messages.removeAll()
        setRunPhase(.idle)
        contextTokensUsed = 0
        lastUsage = nil
        sessionPromptTokens = 0
        sessionCachedTokens = 0
        lastToolSchemaCount = 0
        lastRunOutcome = nil
        wastedPromptTokens = 0
        recentLoopObservations = []
        learnedContextWindow = nil
        contextSnapshot = []
        enqueueReset(messages: [])
    }

    func restoreSession(
        id: UUID,
        messages: [Message],
        context: [Message]? = nil,
        learnedContextWindow: Int? = nil
    ) {
        stop()
        setRunPhase(.idle)
        sessionID = id
        self.messages = messages
        contextSnapshot = context ?? messages
        contextTokensUsed = 0
        lastUsage = nil
        sessionPromptTokens = 0
        sessionCachedTokens = 0
        lastToolSchemaCount = 0
        lastRunOutcome = nil
        wastedPromptTokens = 0
        recentLoopObservations = []
        self.learnedContextWindow = learnedContextWindow
        enqueueReset(messages: context ?? messages)
    }
}

extension AgentViewModel {
    private func runStream(
        input: String,
        runID: UUID,
        previousRun: Task<Void, Never>?
    ) async {
        await previousRun?.value
        await lifecycleTask?.value
        await agent.waitUntilIdle()
        await applyRunConfiguration()
        do {
            for try await event in agent.run(input: input, abort: abortSignal) {
                if Task.isCancelled {
                    agentLog.debug("AgentViewModel stream task cancelled mid-stream")
                    break
                }
                handleEvent(event)
            }
        } catch {
            agentLog.error("AgentViewModel stream error: \(error.localizedDescription)")
            setRunPhase(.failed(error.localizedDescription))
        }
        agentLog.debug("AgentViewModel stream task finishing, isStreaming -> false")
        if currentRunID == runID {
            finishRun()
            onStreamingComplete?(self)
        }
    }

    private func applyRunConfiguration() async {
        let scaffolding = ModelScaffolding.detect(for: agent.provider.modelID)
        let format = ModelFormatConfig.detect(for: agent.provider.modelID)
        var base = systemPrompt.isEmpty ? "You are a helpful assistant." : systemPrompt
        if !format.supportsReasoningContent {
            base += "\n<think>brief reasoning</think>\nyour final answer"
        }
        let rendered = ProjectContext.buildSystemPrompt(
            base: base,
            projectPath: projectPath,
            guidance: scaffolding.promptAddendum
        )
        let effectiveThreshold = Self.effectiveCompactionThreshold(
            user: AppSettings.contextCompactionThreshold,
            scaffolding: scaffolding
        )
        let currentConfig = await agent.config.overlaying(
            systemPrompt: rendered,
            temperature: temperature,
            maxTokens: maxTokens,
            contextWindow: effectiveContextWindow,
            compactionEnabled: compactionEnabled,
            compactionTriggerFraction: effectiveThreshold,
            meterEnabled: AppSettings.contextMeterEnabled,
            meterDetail: scaffolding.meterDetail
        )
        await agent.applyConfig(currentConfig)
    }

    private func finishRun() {
        switch runPhase {
        case .streaming, .compacting:
            setRunPhase(.idle)
        case .idle, .failed:
            break
        }
    }

    private func compressNow() {
        guard !isStreaming else { return }
        setRunPhase(.compacting)
        let runID = UUID()
        currentRunID = runID
        let previousRun = streamTask
        streamTask = Task { [weak self] in
            await self?.runCompaction(runID: runID, previousRun: previousRun)
        }
    }

    private func runCompaction(runID: UUID, previousRun: Task<Void, Never>?) async {
        await previousRun?.value
        await lifecycleTask?.value
        await agent.waitUntilIdle()
        let beforeCount = await agent.messages.count
        let didCompact = await agent.compactNow()
        guard currentRunID == runID else { return }
        setRunPhase(.idle)
        if didCompact {
            contextSnapshot = await agent.messages
        }
        refreshContextTokensUsed()
        let note = didCompact
            ? "Compacted \(beforeCount) messages into a summary; recent context preserved."
            : "Nothing to compact — not enough conversation history yet."
        messages.append(Message(role: .assistant, content: [.text(TextContent(text: note))]))
    }

    func refreshContextTokensUsed() {
        Task { [weak self] in
            guard let self else { return }
            let raw = await agent.estimatedRequestTokens()
            let calibration = await agent.tokenCalibration
            contextTokensUsed = Int((Double(raw) * calibration).rounded(.up))
        }
    }

    private func enqueueReset(messages: [Message]) {
        let previous = streamTask
        lifecycleTask = Task {
            await previous?.value
            await agent.waitUntilIdle()
            _ = await agent.reset(messages: messages)
        }
    }
}
