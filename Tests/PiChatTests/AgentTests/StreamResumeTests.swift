import Foundation
@testable import PiChat
import Testing

// MARK: - Flaky provider for mid-stream resume tests

/// Fails the first `failures` calls mid-stream (after partial text), then
/// streams a clean answer. `failureMode` selects whether the failure arrives
/// as an in-band `.error` event or a thrown stream error.
final class FlakyStreamProvider: Provider, @unchecked Sendable {
    enum FailureMode {
        case errorEvent
        case thrown
    }

    let name = "flaky"
    let modelID = "flaky-model"

    private let lock = NSLock()
    private var failuresRemaining: Int
    private let failureMode: FailureMode
    private(set) var callCount = 0

    init(failures: Int, failureMode: FailureMode = .errorEvent) {
        failuresRemaining = failures
        self.failureMode = failureMode
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        let shouldFail = lock.withLock {
            callCount += 1
            if failuresRemaining > 0 {
                failuresRemaining -= 1
                return true
            }
            return false
        }
        return AsyncThrowingStream { continuation in
            continuation.yield(.start)
            if shouldFail {
                continuation.yield(.textDelta("partial "))
                switch failureMode {
                case .errorEvent:
                    continuation.yield(.error(ProviderError.httpError(
                        statusCode: 503,
                        message: "server overloaded"
                    )))
                    continuation.finish()
                case .thrown:
                    continuation.finish(throwing: ProviderError.httpError(
                        statusCode: 503,
                        message: "server overloaded"
                    ))
                }
            } else {
                continuation.yield(.textDelta("full answer"))
                continuation.yield(.done(finishReason: .stop))
                continuation.finish()
            }
        }
    }
}

// MARK: - Mid-stream retry/resume

struct StreamResumeTests {
    private let fastRetry = RetryPolicy(maxAttempts: 2, baseDelay: 0.01, maxDelay: 0.01)

    private func runAgent(
        _ provider: FlakyStreamProvider,
        retryPolicy: RetryPolicy?
    ) async throws -> (events: [AgentEvent], messages: [Message]) {
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        await agent.applyConfig(AgentConfig(streamRetryPolicy: retryPolicy))
        var events: [AgentEvent] = []
        for try await event in agent.run(input: "Hello") {
            events.append(event)
        }
        let messages = await agent.messages
        return (events, messages)
    }

    @Test func `resumes after retryable error event without replaying turn`() async throws {
        let provider = FlakyStreamProvider(failures: 1, failureMode: .errorEvent)
        let (events, messages) = try await runAgent(provider, retryPolicy: fastRetry)

        #expect(provider.callCount == 2, "Should retry the transient failure")
        let assistantTexts = messages.filter { $0.role == .assistant }.map(\.contentText)
        #expect(assistantTexts == ["full answer"], "Partial text must be discarded, not concatenated")
        #expect(messages.filter { $0.role == .user }.count == 1, "User turn must not be replayed")

        let errorEvents = events.filter { event in
            if case .error = event {
                return true
            }
            return false
        }
        #expect(errorEvents.isEmpty, "Retried failures should not surface as errors")

        let assistantStarts = events.filter { event in
            if case let .messageStart(msg) = event {
                return msg.role == .assistant
            }
            return false
        }
        #expect(assistantStarts.count == 1, "Retry must reuse the same assistant message identity")
    }

    @Test func `resumes after thrown mid-stream error`() async throws {
        let provider = FlakyStreamProvider(failures: 1, failureMode: .thrown)
        let (events, messages) = try await runAgent(provider, retryPolicy: fastRetry)

        #expect(provider.callCount == 2)
        let assistantTexts = messages.filter { $0.role == .assistant }.map(\.contentText)
        #expect(assistantTexts == ["full answer"])
        let errorEvents = events.filter { event in
            if case .error = event {
                return true
            }
            return false
        }
        #expect(errorEvents.isEmpty)
    }

    @Test func `does not resume on fatal error`() async throws {
        let provider = FatalStreamProvider()
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        await agent.applyConfig(AgentConfig(streamRetryPolicy: fastRetry))
        var events: [AgentEvent] = []
        for try await event in agent.run(input: "Hello") {
            events.append(event)
        }

        #expect(provider.callCount == 1)
        let errorEvents = events.filter { event in
            if case .error = event {
                return true
            }
            return false
        }
        // Pre-existing semantics: in-band errors surface twice — once from the
        // stream consumer and once from the wrapped throw in the run wrapper.
        #expect(errorEvents.count == 2)
    }

    @Test func `gives up after exhausting retry attempts`() async throws {
        let provider = FlakyStreamProvider(failures: 10, failureMode: .errorEvent)
        let exhausted = RetryPolicy(maxAttempts: 3, baseDelay: 0.01, maxDelay: 0.01)
        let (events, messages) = try await runAgent(provider, retryPolicy: exhausted)

        #expect(provider.callCount == 3)
        let errorEvents = events.filter { event in
            if case .error = event {
                return true
            }
            return false
        }
        #expect(errorEvents.count == 2, "Final failure surfaces via consumer + wrapper")
        #expect(messages.filter { $0.role == .assistant }.isEmpty, "No partial assistant message kept")
    }

    @Test func `nil policy disables resume`() async throws {
        let provider = FlakyStreamProvider(failures: 1, failureMode: .errorEvent)
        let (events, _) = try await runAgent(provider, retryPolicy: nil)

        #expect(provider.callCount == 1)
        let errorEvents = events.filter { event in
            if case .error = event {
                return true
            }
            return false
        }
        #expect(errorEvents.count == 2)
    }
}

/// Always fails with a fatal (non-transient) in-band error.
final class FatalStreamProvider: Provider, @unchecked Sendable {
    let name = "fatal"
    let modelID = "fatal-model"
    private(set) var callCount = 0

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            callCount += 1
            continuation.yield(.start)
            continuation.yield(.error(ProviderError.apiError("Invalid model name")))
            continuation.finish()
        }
    }
}
