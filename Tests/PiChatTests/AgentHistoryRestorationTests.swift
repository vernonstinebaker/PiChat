import Foundation
@testable import PIChat
import Testing

final class MultiCallCapturingProvider: Provider, @unchecked Sendable {
    let name = "multi-capturing"
    let modelID: String
    private let state = MultiCallCapturedState()

    var capturedCalls: [[Message]] {
        get async { await state.calls }
    }

    init(modelID: String) {
        self.modelID = modelID
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                await state.record(messages: messages)
                continuation.yield(.start)
                continuation.yield(.textDelta("ok"))
                continuation.yield(.done(finishReason: .stop))
                continuation.finish()
            }
        }
    }
}

actor MultiCallCapturedState {
    private(set) var calls: [[Message]] = []
    func record(messages: [Message]) {
        calls.append(messages)
    }
}

@Suite struct AgentHistoryRestorationTests {
    @MainActor
    @Test func restoredSessionSendsFullHistoryToProvider() async throws {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerBaseURL = "http://127.0.0.1:5801"

        let session = AgentSession(title: "Restored")
        session.selectedModel = "test-model"
        session.messages = [
            ChatMessage(role: "user", content: "What is the capital of France?"),
            ChatMessage(role: "assistant", content: "Paris.")
        ]
        test.state.sessionService.sessions = [session]
        test.state.sessionService.selectedSession = session
        test.trackSession(session)

        let provider = MultiCallCapturingProvider(modelID: "test-model")
        test.state.providerService.providerFactory = { _, _ in provider }

        let vm = test.state.agentViewModel(for: session)
        vm.send("And what is the capital of Germany?")

        let deadline = Date().addingTimeInterval(10)
        while vm.isStreaming, Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(!vm.isStreaming)

        let calls = await provider.capturedCalls
        #expect(calls.count == 1, "Expected exactly one stream call")
        let sent = calls[0]

        // The provider should receive the full prior history plus the new user message.
        let roles = sent.map(\.role)
        #expect(roles.contains(.user))
        #expect(roles.contains(.assistant))
        let userTexts = sent.filter { $0.role == .user }.map(\.contentText)
        #expect(userTexts.contains("What is the capital of France?"))
        #expect(userTexts.contains("And what is the capital of Germany?"))
        let assistantTexts = sent.filter { $0.role == .assistant }.map(\.contentText)
        #expect(assistantTexts.contains("Paris."))
    }

    @MainActor
    @Test func secondTurnAfterRebuildSendsFullHistory() async throws {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerBaseURL = "http://127.0.0.1:5801"

        let session = AgentSession(title: "MultiTurn")
        session.selectedModel = "test-model"
        test.state.sessionService.sessions = [session]
        test.state.sessionService.selectedSession = session
        test.trackSession(session)

        let provider = MultiCallCapturingProvider(modelID: "test-model")
        test.state.providerService.providerFactory = { _, _ in provider }

        let vm = test.state.agentViewModel(for: session)

        vm.send("first turn")
        let deadline1 = Date().addingTimeInterval(10)
        while vm.isStreaming, Date() < deadline1 {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(!vm.isStreaming)

        // After the first turn completes, onStreamingComplete fires and
        // rebuildViewModel replaces the Agent with a fresh one. The new Agent
        // must carry the conversation history forward.
        let vm2 = test.state.agentViewModel(for: session)
        vm2.send("second turn")
        let deadline2 = Date().addingTimeInterval(10)
        while vm2.isStreaming, Date() < deadline2 {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(!vm2.isStreaming)

        let calls = await provider.capturedCalls
        #expect(calls.count == 2, "Expected two stream calls (one per turn)")

        let secondCall = calls[1]
        let userTexts = secondCall.filter { $0.role == .user }.map(\.contentText)
        #expect(
            userTexts.contains("first turn"),
            "Second stream call must include the first turn's user message"
        )
        #expect(
            userTexts.contains("second turn"),
            "Second stream call must include the second turn's user message"
        )
    }
}
