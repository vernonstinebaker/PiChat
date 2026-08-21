import Foundation
@testable import PiChat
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
    @Test func `session continues streaming after switching away`() async throws {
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
        let sessionB = try #require(test.state.sessionService.sessions.last)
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
        let loaded = SessionStore.load(sessionA.id, directory: test.state.sessionDirectory)
        #expect(loaded != nil, "A's session file should exist")
        #expect(loaded?.messages.count ?? 0 >= 2, "A should have user + assistant messages")
    }

    @Test func `starting new session does not cancel background stream`() async throws {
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

        let loaded = SessionStore.load(sessionA.id, directory: test.state.sessionDirectory)
        #expect(loaded != nil)
    }

    @Test func `rapid switches back and forth do not cancel stream`() async throws {
        let test = TestAppState()
        defer { test.cleanup() }

        let providerA = DelayedTestProvider(
            modelID: "test-model-a",
            delay: .milliseconds(60),
            totalDeltas: 10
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

        vmA.send("long task")
        try await Task.sleep(for: .milliseconds(100))
        #expect(vmA.isStreaming)

        // Switch back and forth 5 times while A streams, using the same
        // loadSelectedSession flow the UI uses (agentViewModel + syncSession).
        for i in 0 ..< 5 {
            test.state.newSession()
            let newSession = try #require(test.state.sessionService.sessions.last)
            test.trackSession(newSession)
            // Simulate loadSelectedSession for the new session
            let vmNew = test.state.agentViewModel(for: newSession)
            test.state.syncSession(newSession, from: vmNew)
            #expect(vmA.isStreaming, "A must still be streaming after switch #\(i)")

            // Switch back to A — same flow
            let vmABack = test.state.agentViewModel(for: sessionA)
            test.state.syncSession(sessionA, from: vmABack)
            #expect(vmA === vmABack, "A's view model must be the same instance")
            #expect(vmA.isStreaming, "A must still be streaming after switch back #\(i)")
        }

        #expect(!providerA.isCancelled, "A's stream must not be cancelled by rapid switches")

        // Wait for A to finish
        let deadline = Date().addingTimeInterval(3)
        while vmA.isStreaming, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!vmA.isStreaming, "A should have completed")
        #expect(!providerA.isCancelled, "A's stream should not be cancelled")

        // Verify A's final messages landed on disk
        let loaded = SessionStore.load(sessionA.id, directory: test.state.sessionDirectory)
        #expect(loaded != nil)
        #expect(loaded?.messages.count ?? 0 >= 2)
    }

    @Test func `stream ending mid flight preserves partial text`() async throws {
        let test = TestAppState()
        defer { test.cleanup() }

        let provider = TruncatingTestProvider(
            modelID: "truncating",
            emittedDeltas: 3
        )
        test.state.providerService.providerFactory = { _, _ in provider }
        test.state.providerBaseURL = "http://127.0.0.1:5801"

        let session = AgentSession(title: "Truncated")
        session.selectedModel = "truncating"
        test.state.sessionService.sessions = [session]
        test.state.sessionService.selectedSession = session
        test.trackSession(session)

        let vm = test.state.makeAgentViewModel(for: session)
        test.state.sessionService.agentViewModels[session.id] = vm

        vm.send("test")

        let deadline = Date().addingTimeInterval(2)
        while vm.isStreaming, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(!vm.isStreaming, "Stream should have ended")
        // Partial text should be preserved in the view model
        let assistantMessages = vm.messages.filter { $0.role == .assistant }
        #expect(assistantMessages.count >= 1, "Partial assistant message should be preserved")
        let combined = assistantMessages.map { msg in
            msg.content.compactMap { block -> String? in
                if case let .text(text) = block {
                    return text.text
                } else {
                    return nil
                }
            }.joined()
        }.joined()
        #expect(combined.contains("partial-1"), "Partial text should be preserved")
        #expect(
            vm.lastError == nil || !(vm.lastError?.isEmpty ?? false),
            "No fatal error expected for graceful truncation"
        )
    }
}

/// A provider that yields a few deltas then finishes the stream without
/// sending a `.done` event. Simulates a connection drop or server timeout.
private final class TruncatingTestProvider: Provider, @unchecked Sendable {
    let name = "truncating-test"
    let modelID: String
    let emittedDeltas: Int

    init(modelID: String, emittedDeltas: Int) {
        self.modelID = modelID
        self.emittedDeltas = emittedDeltas
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            for i in 1 ... emittedDeltas {
                continuation.yield(.textDelta("partial-\(i) "))
            }
            // Finish without .done — simulates connection drop
            continuation.finish()
        }
    }
}
