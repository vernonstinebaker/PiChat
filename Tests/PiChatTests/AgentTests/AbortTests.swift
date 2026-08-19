import Foundation
@testable import PiChat
import Testing

struct AbortTests {
    @Test func `abort initially not aborted`() {
        let signal = AbortSignal()
        #expect(!signal.isAborted)
    }

    @Test func `abort sets flag`() {
        let signal = AbortSignal()
        signal.abort()
        #expect(signal.isAborted)
    }

    @Test func `abort multiple times no crash`() {
        let signal = AbortSignal()
        signal.abort()
        signal.abort()
        signal.abort()
        #expect(signal.isAborted)
    }

    @Test func `abort notifies waiters`() async {
        let signal = AbortSignal()
        Task {
            try? await Task.sleep(nanoseconds: 10_000_000)
            signal.abort()
        }
        await signal.wait()
        #expect(signal.isAborted)
    }

    @Test func `wait returns immediately if already aborted`() async {
        let signal = AbortSignal()
        signal.abort()
        await signal.wait()
        #expect(signal.isAborted)
    }

    @Test func `wait does not block when not aborted`() async {
        let signal = AbortSignal()
        let started = Date()
        Task {
            try? await Task.sleep(nanoseconds: 50_000_000)
            signal.abort()
        }
        await signal.wait()
        let elapsed = Date().timeIntervalSince(started)
        #expect(elapsed < 1.0)
    }

    @Test func `abort after text deltas persists partial assistant message`() async {
        let provider = TwoDeltaThenHangProvider()
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        let abort = AbortSignal()

        let task = Task {
            var events: [AgentEvent] = []
            for try await event in agent.run(input: "hello", abort: abort) {
                events.append(event)
                if
                    events.contains(where: {
                        if case let .messageStart(message) = $0 {
                            return message.role == .assistant && !message.contentText.isEmpty
                        }
                        if case let .messageUpdate(message) = $0 {
                            return !message.contentText.isEmpty
                        }
                        return false
                    })
                {
                    abort.abort()
                }
            }
            return events
        }

        _ = await task.result
        let messages = await agent.messages
        let assistant = messages.last { $0.role == .assistant }
        #expect(assistant != nil, "aborted stream must keep the partial assistant")
        #expect(assistant?.contentText.contains("one") == true)
        #expect(assistant?.contentText.contains("two") == true)
    }
}

final class TwoDeltaThenHangProvider: Provider {
    let name = "two-delta-hang"
    let modelID = "two-delta-hang"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                continuation.yield(.start)
                continuation.yield(.textDelta("one "))
                continuation.yield(.textDelta("two"))
                try? await Task.sleep(for: .milliseconds(50))
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }
}
