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
        let observed = await waitForCondition { vm.messages.count == 2 }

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
    @Test func `stop cancels streaming`() {
        let provider = MockProvider(name: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("Hi")
        vm.stop()

        #expect(!vm.isStreaming)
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
            if case let .thinking(t) = block { return t.thinking }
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
            if case let .thinking(t) = block { return t.thinking }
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
