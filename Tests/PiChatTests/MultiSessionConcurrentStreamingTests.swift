import Foundation
@testable import PIChat
import Testing

/// A test provider that yields a configurable number of text deltas with
/// small delays between them. Used to verify multi-session concurrent
/// streaming behavior.
private final class DelayedTestProvider: Provider, @unchecked Sendable {
    let name = "delayed-test"
    let modelID: String
    let delay: Duration
    let totalDeltas: Int
    private(set) var isCancelled = false

    init(modelID: String, delay: Duration = .milliseconds(50), totalDeltas: Int = 5) {
        self.modelID = modelID
        self.delay = delay
        self.totalDeltas = totalDeltas
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                continuation.yield(.start)
                for i in 1 ... totalDeltas {
                    if Task.isCancelled {
                        isCancelled = true
                        continuation.finish()
                        return
                    }
                    try? await Task.sleep(for: delay)
                    continuation.yield(.textDelta("delta-\(i) "))
                }
                continuation.yield(.done(finishReason: .stop))
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}

@Suite("Multi-session concurrent streaming")
@MainActor
struct MultiSessionConcurrentStreamingTests {
    @Test func sessionContinuesStreamingAfterSwitchingAway() async throws {
        let test = TestAppState()
        defer { test.cleanup() }

        let providerA = DelayedTestProvider(
            modelID: "test-model-a",
            delay: .milliseconds(80),
            totalDeltas: 4
        )
        test.state.providerService.providerFactory = { _, _ in providerA }
        test.state.providerBaseURL = "http://127.0.0.1:5801"

        let sessionA = AgentSession(title: "A")
        sessionA.selectedModel = "test-model-a"
        test.state.sessionService.sessions = [sessionA]
        test.state.sessionService.selectedSession = sessionA
        test.trackSession(sessionA)

        let vmA = test.state.makeAgentViewModel(for: sessionA)
        test.state.sessionService.agentViewModels[sessionA.id] = vmA

        // Start streaming in A
        vmA.send("hello from A")

        // Wait long enough for A to start producing deltas but not finish
        try await Task.sleep(for: .milliseconds(120))
        #expect(vmA.isStreaming, "A should still be streaming")

        // Switch to a new session — A must continue
        test.state.newSession()
        let sessionB = test.state.sessionService.sessions.last!
        test.trackSession(sessionB)

        #expect(test.state.sessionService.agentViewModels[sessionA.id] === vmA)
        #expect(vmA.isStreaming, "A must still be streaming after switching to a new session")
        #expect(!providerA.isCancelled)

        // Wait for A to finish (4 deltas × 80ms = 320ms, give it 2s)
        let deadline = Date().addingTimeInterval(2)
        while vmA.isStreaming, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!vmA.isStreaming, "A should have completed streaming")
        #expect(!providerA.isCancelled, "A's stream should not have been cancelled")

        // A's messages should be persisted to disk
        let loaded = SessionStore.load(sessionA.id)
        #expect(loaded != nil, "A's session file should exist")
        #expect(loaded?.messages.count ?? 0 >= 2, "A should have user + assistant messages")
    }

    @Test func startingNewSessionDoesNotCancelBackgroundStream() async throws {
        let test = TestAppState()
        defer { test.cleanup() }

        let providerA = DelayedTestProvider(
            modelID: "test-model-a",
            delay: .milliseconds(80),
            totalDeltas: 4
        )
        test.state.providerService.providerFactory = { _, _ in providerA }
        test.state.providerBaseURL = "http://127.0.0.1:5801"

        let sessionA = AgentSession(title: "Background")
        sessionA.selectedModel = "test-model-a"
        test.state.sessionService.sessions = [sessionA]
        test.state.sessionService.selectedSession = sessionA
        test.trackSession(sessionA)

        let vmA = test.state.makeAgentViewModel(for: sessionA)
        test.state.sessionService.agentViewModels[sessionA.id] = vmA

        vmA.send("background task")
        try await Task.sleep(for: .milliseconds(120))
        #expect(vmA.isStreaming)

        // Start a brand new session — A must continue
        test.state.newSession()
        if let newSession = test.state.sessionService.sessions.last {
            test.trackSession(newSession)
        }

        #expect(vmA.isStreaming, "A must continue streaming when a new session is started")
        #expect(!providerA.isCancelled)

        let deadline = Date().addingTimeInterval(2)
        while vmA.isStreaming, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!vmA.isStreaming)
        #expect(!providerA.isCancelled)

        let loaded = SessionStore.load(sessionA.id)
        #expect(loaded != nil)
    }
}
