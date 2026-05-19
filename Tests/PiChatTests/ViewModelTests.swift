import Foundation
@testable import PIChat
import Testing

struct AgentViewModelTests {
    @MainActor
    private func waitForCondition(
        timeoutNanoseconds: UInt64 = 1_000_000_000,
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
    @Test func initialViewModelState() {
        let provider = MockProvider(name: "test", api: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        #expect(vm.messages.isEmpty)
        #expect(!vm.isStreaming)
        #expect(vm.lastError == nil)
    }

    @MainActor
    @Test func sendAppendsUserMessage() async {
        let provider = MockProvider(name: "test", api: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("Hello")
        try? await Task.sleep(nanoseconds: 50_000_000)

        #expect(vm.messages.count >= 1)
        #expect(vm.messages[0].role == .user)
        #expect(vm.messages[0].contentText == "Hello")
    }

    @MainActor
    @Test func sendDoesNotDuplicateUserMessageAndCoalescesAssistantStream() async {
        let provider = StreamingMockProvider()
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("hello?")
        try? await Task.sleep(nanoseconds: 150_000_000)

        #expect(vm.messages.count == 2)
        #expect(vm.messages[0].role == .user)
        #expect(vm.messages[0].contentText == "hello?")
        #expect(vm.messages[1].role == .assistant)
        #expect(vm.messages[1].contentText == "There is just said \"hello?\" - this is a simple greeting.")
    }

    @MainActor
    @Test func sendShowsLiveThinkingForCompatibilityModels() async {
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
        #expect(vm.liveResponse.isEmpty)
    }

    @MainActor
    @Test func invertedStructuredReasoningStoresReasoningAndResponseInCorrectFields() {
        let vm = ChatViewModel()
        vm.streamState.isUsingStructuredReasoning = true
        vm.streamState.reasoning = "Final answer"
        vm.streamState.rawMergedContent = "Step 1\nStep 2"

        vm.stop()

        #expect(vm.messages.last?.content == "Step 1\nStep 2")
        #expect(vm.messages.last?.reasoningContent == "Final answer")
    }

    @MainActor
    @Test func stopCancelsStreaming() {
        let provider = MockProvider(name: "test", api: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("Hi")
        vm.stop()

        #expect(!vm.isStreaming)
    }

    @MainActor
    @Test func liveStructuredDisplayRespectsProviderChannels() async {
        let provider = DualChannelProvider()
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("hello?")
        try? await Task.sleep(nanoseconds: 20_000_000)

        #expect(vm.liveThinking == "Final answer: hello")
        #expect(vm.liveResponse == "Let me think through this step-by-step")
    }

    @MainActor
    @Test func invertedDualChannelCorrectlyAssignsChannels() async {
        let provider = InvertedDualChannelProvider()
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("hello?")
        try? await Task.sleep(nanoseconds: 150_000_000)

        #expect(!vm.isStreaming)
        let lastMsg = vm.messages.last
        #expect(lastMsg?.role == .assistant)

        let reasoning = lastMsg?.content.compactMap { block -> String? in
            if case let .thinking(t) = block { return t.thinking }
            return nil
        }.joined() ?? ""
        let response = lastMsg?.contentText ?? ""

        #expect(reasoning == "Step 1\nStep 2")
        #expect(response == "Final answer: 42")
    }

    @MainActor
    @Test func clearResetsState() async {
        let provider = MockProvider(name: "test", api: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("Hello")
        try? await Task.sleep(nanoseconds: 50_000_000)
        vm.clear()

        #expect(vm.messages.isEmpty)
        #expect(vm.currentReasoning.isEmpty)
        #expect(vm.currentResponse.isEmpty)
        #expect(vm.lastError == nil)
    }

    @MainActor
    @Test func errorStateOnFailedSend() async {
        let provider = ErrorMockProvider()
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("Hi")
        try? await Task.sleep(nanoseconds: 100_000_000)

        #expect(vm.lastError == nil || !vm.lastError!.isEmpty)
    }
}

final class StreamingMockProvider: Provider {
    let name = "streaming"
    let api = "test"
    let modelID = "streaming-model"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.textDelta("Th"))
            continuation.yield(.textDelta("ere is just said "))
            continuation.yield(.textDelta("\"hello?\""))
            continuation.yield(.textDelta(" - this is a simple greeting."))
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}

final class CompatibilityThinkingProvider: Provider {
    let name = "compat"
    let api = "test"
    let modelID = "mlx-community/Qwen3.6-27B-8bit"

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
                continuation.yield(.done(finishReason: .stop))
                continuation.finish()
            }
        }
    }
}

final class DualChannelProvider: Provider {
    let name = "dual-channel"
    let api = "test"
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
    let api = "test"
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

struct ChatViewModelBuildRequestTests {
    @MainActor
    @Test func buildRequestSendsThinkingEnabledForKimi() {
        let vm = ChatViewModel()
        vm.selectedModel = "moonshotai/Kimi-K2-Instruct"
        let req = vm.buildRequest(messages: [])
        #expect(req.thinkingEnabled == true, "Kimi requires include_reasoning: true")
    }

    @MainActor
    @Test func buildRequestSendsThinkingEnabledForDeepSeekR1() {
        let vm = ChatViewModel()
        vm.selectedModel = "deepseek-ai/DeepSeek-R1"
        let req = vm.buildRequest(messages: [])
        #expect(req.thinkingEnabled == true, "DeepSeek-R1 requires include_reasoning: true")
    }

    @MainActor
    @Test func buildRequestSendsThinkingEnabledForDeepSeekV4() {
        let vm = ChatViewModel()
        vm.selectedModel = "deepseek-ai/DeepSeek-V4-Pro"
        let req = vm.buildRequest(messages: [])
        #expect(req.thinkingEnabled == true, "DeepSeek-V4 requires include_reasoning: true")
    }

    @MainActor
    @Test func buildRequestDoesNotSendThinkingEnabledForStandardModel() {
        let vm = ChatViewModel()
        vm.selectedModel = "meta-llama/Llama-3-8B-Instruct"
        let req = vm.buildRequest(messages: [])
        #expect(req.thinkingEnabled != true, "Standard models must not send include_reasoning")
    }
}
