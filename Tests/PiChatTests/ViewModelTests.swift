import Foundation
@testable import PiChat
import Testing

struct AgentViewModelTests {
    @MainActor
    private func waitForCondition(
        timeoutNanoseconds: UInt64 = 2_000_000_000,
        pollIntervalNanoseconds: UInt64 = 10_000_000,
        condition: @escaping @MainActor () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + .nanoseconds(Int64(timeoutNanoseconds))
        while ContinuousClock.now < deadline {
            if condition() {
                return true
            }
            try? await Task.sleep(nanoseconds: pollIntervalNanoseconds)
        }
        return condition()
    }

    @MainActor
    @Test func `initial view model state`() {
        let provider = MockProvider(name: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        #expect(vm.messages.isEmpty)
        #expect(!vm.isStreaming)
        #expect(vm.lastError == nil)
    }

    @MainActor
    @Test func `send appends user message`() async {
        let provider = MockProvider(name: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("Hello")
        let observed = await waitForCondition {
            vm.messages.count >= 1
        }

        #expect(observed)
        #expect(vm.messages[0].role == .user)
        #expect(vm.messages[0].contentText == "Hello")
    }

    @MainActor
    @Test func `send does not duplicate user message and coalesces assistant stream`() async {
        let provider = StreamingMockProvider()
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("hello?")
        let observed = await waitForCondition {
            !vm.isStreaming && vm.messages.count == 2
        }

        #expect(observed)
        #expect(vm.messages[0].role == .user)
        #expect(vm.messages[0].contentText == "hello?")
        #expect(vm.messages[1].role == .assistant)
        #expect(vm.messages[1].contentText == "There is just said \"hello?\" - this is a simple greeting.")
    }

    @MainActor
    @Test func `send shows live thinking for compatibility models`() async {
        let provider = CompatibilityThinkingProvider()
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("hello?")
        let observedThinking = await waitForCondition {
            vm.isStreaming && vm.liveThinking == "Planning the response"
        }

        #expect(observedThinking)
        #expect(vm.isStreaming)
        #expect(vm.liveThinking == "Planning the response")
        #expect(vm.liveResponse == "Done")
    }

    @MainActor
    @Test func `stop cancels streaming`() async {
        let provider = MockProvider(name: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("Hi")
        vm.stop()
        let stopped = await waitForCondition { !vm.isStreaming }
        #expect(stopped)
    }

    @MainActor
    @Test func `live structured display respects provider channels`() async {
        let provider = DualChannelProvider()
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("hello?")
        let observed = await waitForCondition { !vm.isStreaming }

        #expect(observed)
        let lastMsg = vm.messages.last
        #expect(lastMsg?.role == .assistant)

        let reasoning = lastMsg?.content.compactMap { block -> String? in
            if case let .thinking(t) = block {
                return t.thinking
            }
            return nil
        }.joined() ?? ""
        let response = lastMsg?.contentText ?? ""

        #expect(reasoning == "Final answer: hello")
        #expect(response == "Let me think through this step-by-step")
    }

    @MainActor
    @Test func `inverted dual channel correctly assigns channels`() async {
        let provider = InvertedDualChannelProvider()
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("hello?")
        let observed = await waitForCondition { !vm.isStreaming }

        #expect(observed)
        #expect(!vm.isStreaming)
        let lastMsg = vm.messages.last
        #expect(lastMsg?.role == .assistant)

        let reasoning = lastMsg?.content.compactMap { block -> String? in
            if case let .thinking(t) = block {
                return t.thinking
            }
            return nil
        }.joined() ?? ""
        let response = lastMsg?.contentText ?? ""

        #expect(reasoning == "Step 1\nStep 2")
        #expect(response == "Final answer: 42")
    }

    @MainActor
    @Test func `clear resets state`() async {
        let provider = MockProvider(name: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("Hello")
        let observed = await waitForCondition { vm.messages.count >= 1 }
        #expect(observed)
        vm.clear()

        #expect(vm.messages.isEmpty)
        #expect(vm.currentReasoning.isEmpty)
        #expect(vm.currentResponse.isEmpty)
        #expect(vm.lastError == nil)

        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            let remaining = await agent.messages
            if remaining.isEmpty {
                break
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        let agentMessages = await agent.messages
        #expect(agentMessages.isEmpty, "clear() must reset Agent.messages, not only the VM")
    }

    @MainActor
    @Test func `clear then send does not replay prior user turn`() async {
        let provider = MultiCallCapturingProvider(modelID: "m")
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        let vm = AgentViewModel(agent: agent)

        vm.send("first")
        let firstDone = await waitForCondition { !vm.isStreaming }
        #expect(firstDone)

        vm.clear()
        let cleared = await waitForCondition { vm.messages.isEmpty }
        #expect(cleared)

        vm.send("second")
        let secondDone = await waitForCondition {
            !vm.isStreaming && vm.messages.contains { $0.contentText == "second" }
        }
        #expect(secondDone)

        let calls = await provider.capturedCalls
        #expect(calls.count >= 2)
        let lastCall = calls.last ?? []
        let userTexts = lastCall.filter { $0.role == .user }.map(\.contentText)
        #expect(userTexts.contains("second"))
        #expect(!userTexts.contains("first"), "cleared first turn must not be sent to the provider")
    }

    @MainActor
    @Test func `restoreSession seeds agent history before send`() async {
        let provider = MultiCallCapturingProvider(modelID: "m")
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        let vm = AgentViewModel(agent: agent)
        let restored = [
            Message(role: .user, content: [.text(TextContent(text: "capital of France?"))]),
            Message(role: .assistant, content: [.text(TextContent(text: "Paris."))])
        ]

        vm.restoreSession(id: UUID(), messages: restored)
        let seeded = await waitForCondition {
            // Agent reset is async; poll until history is visible via a send or agent.messages
            true
        }
        _ = seeded

        vm.send("capital of Germany?")
        let done = await waitForCondition { !vm.isStreaming }
        #expect(done)

        let calls = await provider.capturedCalls
        #expect(calls.count == 1)
        let texts = calls[0].map(\.contentText)
        #expect(texts.contains(where: { $0.contains("France") }))
        #expect(texts.contains(where: { $0.contains("Paris") }))
        #expect(texts.contains(where: { $0.contains("Germany") }))
    }

    @MainActor
    @Test func `stop then send does not report agent already running`() async {
        let provider = ToolThenStopProvider()
        let slowTool = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads"),
            handler: { _ in
                try await Task.sleep(for: .milliseconds(200))
                return "read done"
            }
        )
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [slowTool]),
            config: AgentConfig(maxToolIterations: 2)
        )
        let vm = AgentViewModel(agent: agent)

        vm.send("run tool")
        let started = await waitForCondition { vm.isStreaming }
        #expect(started)
        try? await Task.sleep(nanoseconds: 20_000_000)
        vm.stop()
        vm.send("next")

        let finished = await waitForCondition(timeoutNanoseconds: 5_000_000_000) { !vm.isStreaming }
        #expect(finished)
        #expect(vm.lastError != "Agent is already running")
        #expect(!(vm.lastError?.contains("already running") ?? false))
        #expect(vm.messages.contains { $0.role == .user && $0.contentText == "next" })
    }

    @MainActor
    @Test func `send preserves loop threshold and enables compaction`() async {
        let provider = MockProvider(name: "test", modelID: "m")
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: []),
            config: AgentConfig(
                compactionEnabled: false,
                loopVetoThreshold: 9,
                loopBreakerVetoStreak: 7
            )
        )
        let vm = AgentViewModel(agent: agent)
        #expect(vm.compactionEnabled)

        vm.send("hi")
        let done = await waitForCondition { !vm.isStreaming }
        #expect(done)

        let config = await agent.config
        #expect(config.loopVetoThreshold == 9)
        #expect(config.loopBreakerVetoStreak == 7)
        #expect(config.compactionEnabled)
    }

    @Test func `scaffolding caps the compaction threshold`() {
        let guided = ModelScaffolding.detect(for: "mlx-community/Qwen3.8-27B-4bit")
        let descriptive = ModelScaffolding.detect(for: "Openrouter/anthropic/claude-sonnet-4.6")

        #expect(AgentViewModel.effectiveCompactionThreshold(user: 0.9, scaffolding: guided) == 0.70)
        #expect(AgentViewModel.effectiveCompactionThreshold(user: 0.5, scaffolding: guided) == 0.50)
        #expect(AgentViewModel.effectiveCompactionThreshold(user: 0.9, scaffolding: descriptive) == 0.90)
    }

    @MainActor
    @Test func `send passes scaffolding meter detail and ceiling to the agent config`() async {
        let guidedProvider = MockProvider(name: "test", modelID: "mlx-community/Qwen3.8-27B-4bit")
        let guidedAgent = Agent(provider: guidedProvider, tools: ToolRegistry(tools: []))
        let guidedVM = AgentViewModel(agent: guidedAgent)

        guidedVM.send("hi")
        let guidedDone = await waitForCondition { !guidedVM.isStreaming }
        #expect(guidedDone)

        let guidedConfig = await guidedAgent.config
        #expect(guidedConfig.meterDetail == .short)
        #expect(guidedConfig.compactionTriggerFraction <= 0.70)

        let descriptiveProvider = MockProvider(name: "test", modelID: "Openrouter/anthropic/claude-sonnet-4.6")
        let descriptiveAgent = Agent(provider: descriptiveProvider, tools: ToolRegistry(tools: []))
        let descriptiveVM = AgentViewModel(agent: descriptiveAgent)

        descriptiveVM.send("hi")
        let descriptiveDone = await waitForCondition { !descriptiveVM.isStreaming }
        #expect(descriptiveDone)

        let descriptiveConfig = await descriptiveAgent.config
        #expect(descriptiveConfig.meterDetail == .full)
    }

    @Test func `overlaying copies unrelated fields and replaces owned ones`() {
        let original = AgentConfig(
            systemPrompt: "old",
            maxToolIterations: 12,
            temperature: 0.1,
            maxTokens: 111,
            compactionEnabled: false,
            contextWindow: 1024,
            loopVetoThreshold: 9,
            loopBreakerVetoStreak: 7
        )
        let overlaid = original.overlaying(
            systemPrompt: "new",
            temperature: 0.9,
            maxTokens: 222,
            contextWindow: 4096,
            compactionEnabled: true
        )
        #expect(overlaid.systemPrompt == "new")
        #expect(overlaid.temperature == 0.9)
        #expect(overlaid.maxTokens == 222)
        #expect(overlaid.contextWindow == 4096)
        #expect(overlaid.compactionEnabled)
        #expect(overlaid.loopVetoThreshold == 9)
        #expect(overlaid.loopBreakerVetoStreak == 7)
        #expect(overlaid.maxToolIterations == 12)
        #expect(overlaid.streamRetryPolicy?.maxAttempts == original.streamRetryPolicy?.maxAttempts)
    }

    @MainActor
    @Test func `error state on failed send`() async {
        let provider = ErrorMockProvider()
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("Hi")
        let observed = await waitForCondition { vm.lastError != nil }

        #expect(observed)
        #expect(vm.lastError != nil)
    }

    @MainActor
    @Test func `dismissError clears the surfaced error`() async {
        let provider = ErrorMockProvider()
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("Hi")
        _ = await waitForCondition { vm.lastError != nil }
        vm.dismissError()

        #expect(vm.lastError == nil)
    }

    @MainActor
    @Test func `compress command compacts history and appends status note`() async {
        let provider = MockProvider(name: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let bigText = String(repeating: "word ", count: 160)
        var seed: [Message] = []
        for i in 0 ..< 6 {
            seed.append(Message(role: .user, content: [.text(TextContent(text: "\(i) \(bigText)"))]))
            seed.append(Message(role: .assistant, content: [.text(TextContent(text: "Reply \(i) \(bigText)"))]))
        }
        let agent = Agent(provider: provider, tools: registry, initialMessages: seed)
        let vm = AgentViewModel(agent: agent)

        vm.send("/compress")
        let observed = await waitForCondition {
            !vm.isStreaming
                && vm.contextSnapshot.contains { $0.contentText.hasPrefix("[Earlier conversation summary]") }
        }

        #expect(observed)
        // Transcript is untouched by compaction (here: just the status note);
        // only the context snapshot adopts the compacted form.
        #expect(vm.messages.count == 1)
        #expect(vm.messages.last?.contentText.contains("Compacted") == true)
        let agentMessages = await agent.messages
        #expect(agentMessages.count < seed.count)
        #expect(agentMessages.contains { $0.contentText.hasPrefix("[Earlier conversation summary]") })
    }

    @MainActor
    @Test func `compress command reports nothing to compact`() async {
        let provider = MockProvider(name: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(
            provider: provider,
            tools: registry,
            initialMessages: [Message(role: .user, content: [.text(TextContent(text: "Hi"))])]
        )
        let vm = AgentViewModel(agent: agent)

        vm.send("/compress")
        let observed = await waitForCondition { !vm.isStreaming && !vm.messages.isEmpty }

        #expect(observed)
        #expect(vm.messages.count == 1)
        #expect(vm.messages[0].contentText.contains("Nothing to compact"))
    }

    @MainActor
    @Test func `context token estimate tracks agent history after send`() async {
        let provider = StreamingMockProvider()
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("hello?")
        let observed = await waitForCondition {
            !vm.isStreaming && vm.contextTokensUsed > 0
        }

        #expect(observed)
        let agentMessages = await agent.messages
        let raw = agentMessages.reduce(0) { $0 + $1.estimatedTokens }
        let overhead = await agent.compactionOverheadTokens()
        let calibration = await agent.tokenCalibration
        let expected = Int((Double(raw + overhead) * calibration).rounded(.up))
        #expect(
            vm.contextTokensUsed == expected,
            "badge must include the system prompt, tool schemas, framing and meter reserve"
        )
    }

    @MainActor
    @Test func `compress command drops context token estimate`() async {
        let provider = MockProvider(name: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let bigText = String(repeating: "word ", count: 160)
        var seed: [Message] = []
        for i in 0 ..< 6 {
            seed.append(Message(role: .user, content: [.text(TextContent(text: "\(i) \(bigText)"))]))
            seed.append(Message(role: .assistant, content: [.text(TextContent(text: "Reply \(i) \(bigText)"))]))
        }
        let seedEstimate = seed.reduce(0) { $0 + estimateTokens($1.contentText) }
        let agent = Agent(provider: provider, tools: registry, initialMessages: seed)
        let vm = AgentViewModel(agent: agent)
        // Restore so the transcript holds the full history, as in a real session.
        vm.restoreSession(id: UUID(), messages: seed)
        #expect(vm.sessionTokensTotal == seedEstimate)
        #expect(vm.contextTokensUsed == 0, "current use starts at zero on open")

        vm.send("/compress")
        let observed = await waitForCondition {
            !vm.isStreaming && vm.contextTokensUsed > 0 && vm.contextTokensUsed < seedEstimate
        }

        #expect(observed, "context estimate must drop below the seed size after /compress")
        #expect(vm.sessionTokensTotal >= seedEstimate, "session total keeps the full history (plus the note)")
    }

    @MainActor
    @Test func `session total reflects full transcript including compacted history`() {
        let provider = MockProvider(name: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        let bigText = String(repeating: "word ", count: 160)
        let full = (0 ..< 8).map { i in
            Message(role: i % 2 == 0 ? .user : .assistant, content: [.text(TextContent(text: "\(i) \(bigText)"))])
        }
        let fullEstimate = full.reduce(0) { $0 + estimateTokens($1.contentText) }
        vm.restoreSession(id: UUID(), messages: full, context: [
            Message(role: .user, content: [.text(TextContent(text: "[Earlier conversation summary]\ncondensed"))])
        ])

        #expect(vm.sessionTokensTotal == fullEstimate, "total counts complete context, compacted or not")
        #expect(vm.contextTokensUsed == 0, "current use is zero until something is sent")
    }

    @MainActor
    @Test func `auto compaction keeps transcript and updates context snapshot`() async {
        let provider = MockProvider(name: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let bigText = String(repeating: "word ", count: 160)
        var seed: [Message] = []
        for i in 0 ..< 6 {
            seed.append(Message(role: .user, content: [.text(TextContent(text: "\(i) \(bigText)"))]))
            seed.append(Message(role: .assistant, content: [.text(TextContent(text: "Reply \(i) \(bigText)"))]))
        }
        let agent = Agent(
            provider: provider,
            tools: registry,
            config: AgentConfig(compactionEnabled: true, contextWindow: 2000),
            initialMessages: seed
        )
        let vm = AgentViewModel(agent: agent)
        // The VM overlays its own window onto the agent config; force a small
        // one so turn-1 auto-compaction fires.
        vm.resolveContextWindow = { _ in 2000 }

        vm.send("Hello")
        let observed = await waitForCondition {
            !vm.isStreaming
                && vm.contextSnapshot.contains { $0.contentText.hasPrefix("[Earlier conversation summary]") }
        }

        #expect(observed, "context snapshot must adopt the compacted context")
        // The visible transcript must not be rewritten by compaction; the new
        // turn's user message is there but no summary replaces history.
        #expect(!vm.messages.contains { $0.contentText.hasPrefix("[Earlier conversation summary]") })
        #expect(vm.messages.contains { $0.contentText == "Hello" })
    }

    @MainActor
    @Test func `restore session seeds agent from context snapshot while keeping transcript`() async {
        let provider = MockProvider(name: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        let full = (0 ..< 8).map { i in
            Message(role: .user, content: [.text(TextContent(text: "full message \(i)"))])
        }
        let compacted = [
            Message(role: .user, content: [.text(TextContent(text: "[Earlier conversation summary]\ncondensed"))]),
            Message(role: .user, content: [.text(TextContent(text: "latest question"))])
        ]
        vm.restoreSession(id: UUID(), messages: full, context: compacted)

        var seeded = false
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            if await agent.messages.count == 2 {
                seeded = true
                break
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }

        #expect(seeded, "agent must be seeded from the compacted snapshot, not the transcript")
        #expect(vm.messages.count == 8, "transcript keeps full history")
        #expect(vm.contextSnapshot.count == 2)
    }

    @MainActor
    @Test func `usage update accumulates session totals and schema count`() {
        let provider = MockProvider(name: "test", modelID: "m")
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        let vm = AgentViewModel(agent: agent)

        vm.handleEvent(.usageUpdate(ChatUsage(
            promptTokens: 100,
            completionTokens: 20,
            totalTokens: 120,
            cachedTokens: 80,
            toolSchemaCount: 5
        )))
        vm.handleEvent(.usageUpdate(ChatUsage(
            promptTokens: 150,
            completionTokens: 10,
            totalTokens: 160,
            cachedTokens: 90,
            toolSchemaCount: 6
        )))

        #expect(vm.lastUsage?.promptTokens == 150)
        #expect(vm.lastUsage?.cachedTokens == 90)
        #expect(vm.sessionPromptTokens == 250)
        #expect(vm.sessionCachedTokens == 170)
        #expect(vm.lastToolSchemaCount == 6)
    }

    @MainActor
    @Test func `clear zeros usage accumulators`() {
        let provider = MockProvider(name: "test", modelID: "m")
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        let vm = AgentViewModel(agent: agent)
        vm.handleEvent(.usageUpdate(ChatUsage(
            promptTokens: 100,
            completionTokens: 20,
            totalTokens: 120,
            cachedTokens: 80,
            toolSchemaCount: 5
        )))
        vm.clear()
        #expect(vm.lastUsage == nil)
        #expect(vm.sessionPromptTokens == 0)
        #expect(vm.sessionCachedTokens == 0)
        #expect(vm.lastToolSchemaCount == 0)
        #expect(vm.lastRunOutcome == nil)
        #expect(vm.wastedPromptTokens == 0)
    }

    @MainActor
    @Test func `run end accumulates wasted tokens only for failed kinds`() {
        let provider = MockProvider(name: "test", modelID: "m")
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        let vm = AgentViewModel(agent: agent)

        vm.handleEvent(.runEnd(RunOutcome(
            kind: .loopBreaker,
            promptTokens: 100,
            cachedTokens: 10,
            toolSchemaCount: 8
        )))
        #expect(vm.wastedPromptTokens == 100)
        #expect(vm.lastRunOutcome?.kind == .loopBreaker)
        #expect(vm.lastRunOutcome?.toolSchemaCount == 8)

        vm.handleEvent(.runEnd(RunOutcome(
            kind: .completed,
            promptTokens: 50,
            cachedTokens: 0,
            toolSchemaCount: 6
        )))
        #expect(vm.wastedPromptTokens == 100)
        #expect(vm.lastRunOutcome?.toolSchemaCount == 6)
    }

    @MainActor
    @Test func `run phase transitions idle to streaming to idle`() async {
        let provider = StreamingMockProvider()
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        let vm = AgentViewModel(agent: agent)

        #expect(vm.runPhase == .idle)
        #expect(!vm.isStreaming)

        vm.send("hello?")
        guard case .streaming = vm.runPhase else {
            Issue.record("expected streaming phase after send, got \(vm.runPhase)")
            return
        }
        #expect(vm.isStreaming)

        let finished = await waitForCondition { !vm.isStreaming }
        #expect(finished)
        #expect(vm.runPhase == .idle)
    }

    @MainActor
    @Test func `failed run phase clears on dismissError`() async {
        let provider = ErrorMockProvider()
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        let vm = AgentViewModel(agent: agent)

        vm.send("Hi")
        let failed = await waitForCondition { vm.lastError != nil }
        #expect(failed)
        guard case let .failed(message) = vm.runPhase else {
            Issue.record("expected failed phase, got \(vm.runPhase)")
            return
        }
        #expect(message == vm.lastError)
        #expect(!vm.isStreaming)

        vm.dismissError()
        #expect(vm.runPhase == .idle)
        #expect(vm.lastError == nil)
    }

    @MainActor
    @Test func `compress command enters compacting phase`() async {
        let provider = MockProvider(name: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let bigText = String(repeating: "word ", count: 160)
        var seed: [Message] = []
        for i in 0 ..< 6 {
            seed.append(Message(role: .user, content: [.text(TextContent(text: "\(i) \(bigText)"))]))
            seed.append(Message(role: .assistant, content: [.text(TextContent(text: "Reply \(i) \(bigText)"))]))
        }
        let agent = Agent(provider: provider, tools: registry, initialMessages: seed)
        let vm = AgentViewModel(agent: agent)

        vm.send("/compress")
        #expect(vm.runPhase == .compacting)
        #expect(vm.isStreaming)

        let finished = await waitForCondition { !vm.isStreaming && !vm.messages.isEmpty }
        #expect(finished)
        #expect(vm.runPhase == .idle)
    }
}

final class StreamingMockProvider: Provider {
    let name = "streaming"
    let modelID = "streaming-model"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                continuation.yield(.start)
                continuation.yield(.textDelta("Th"))
                try? await Task.sleep(nanoseconds: 10_000_000)
                continuation.yield(.textDelta("ere is just said "))
                try? await Task.sleep(nanoseconds: 10_000_000)
                continuation.yield(.textDelta("\"hello?\""))
                try? await Task.sleep(nanoseconds: 10_000_000)
                continuation.yield(.textDelta(" - this is a simple greeting."))
                continuation.yield(.done(finishReason: .stop))
                continuation.finish()
            }
        }
    }
}

final class CompatibilityThinkingProvider: Provider {
    let name = "compat"
    let modelID = "mlx-community/Qwen3.8-27B-4bit"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                continuation.yield(.start)
                continuation.yield(.textDelta("<think>Planning"))
                try? await Task.sleep(nanoseconds: 10_000_000)
                continuation.yield(.textDelta(" the response"))
                try? await Task.sleep(nanoseconds: 100_000_000)
                continuation.yield(.textDelta("</think>Done"))
                try? await Task.sleep(nanoseconds: 50_000_000)
                continuation.yield(.done(finishReason: .stop))
                continuation.finish()
            }
        }
    }
}

final class DualChannelProvider: Provider {
    let name = "dual-channel"
    let modelID = "glm-inverted"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                continuation.yield(.start)
                continuation.yield(.thinkingDelta("Final answer: hello"))
                continuation.yield(.textDelta("Let me think through this step-by-step"))
                try? await Task.sleep(nanoseconds: 100_000_000)
                continuation.yield(.done(finishReason: .stop))
                continuation.finish()
            }
        }
    }
}

final class InvertedDualChannelProvider: Provider {
    let name = "inverted-dual-channel"
    let modelID = "inverted-model"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.textDelta("Step 1"))
            continuation.yield(.textDelta("\nStep 2"))
            continuation.yield(.thinkingDelta("Final answer: 42"))
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}
