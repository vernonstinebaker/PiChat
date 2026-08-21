import Foundation
@testable import PiChat
import Testing

struct ToolLoopTrackerTests {
    private func call(_ name: String, _ args: String = #"{"path":"/tmp/a"}"#) -> ToolCall {
        ToolCall(id: "call_\(name)_\(args.hashValue)", name: name, argumentsJSON: args)
    }

    @Test func `no observation for first occurrence`() {
        var tracker = ToolLoopTracker()
        #expect(tracker.observe(calls: [call("read")]).isEmpty)
    }

    @Test func `warn at second consecutive identical call`() {
        var tracker = ToolLoopTracker()
        _ = tracker.observe(calls: [call("read")])
        let observations = tracker.observe(calls: [call("read")])
        #expect(observations.count == 1)
        #expect(observations.first?.level == .warn)
        #expect(observations.first?.tool == "read")
        #expect(observations.first?.count == 2)
    }

    @Test func `veto at third consecutive identical call`() {
        var tracker = ToolLoopTracker()
        _ = tracker.observe(calls: [call("read")])
        _ = tracker.observe(calls: [call("read")])
        let observations = tracker.observe(calls: [call("read")])
        #expect(observations.first?.level == .veto)
        #expect(observations.first?.count == 3)
    }

    @Test func `breaker after two consecutive vetoes of same signature`() {
        var tracker = ToolLoopTracker()
        _ = tracker.observe(calls: [call("read")])
        _ = tracker.observe(calls: [call("read")])
        _ = tracker.observe(calls: [call("read")])
        let firstVeto = tracker.recordVetoed(call("read"))
        #expect(firstVeto == nil)
        let breaker = tracker.recordVetoed(call("read"))
        #expect(breaker?.level == .breaker)
        #expect(breaker?.tool == "read")
    }

    @Test func `streak resets when a different call intervenes`() {
        var tracker = ToolLoopTracker()
        _ = tracker.observe(calls: [call("read")])
        _ = tracker.observe(calls: [call("read")])
        _ = tracker.observe(calls: [call("shell")])
        let observations = tracker.observe(calls: [call("read")])
        #expect(observations.isEmpty, "Read after an intervening shell call is occurrence 1")
    }

    @Test func `different arguments are different signatures`() {
        var tracker = ToolLoopTracker()
        _ = tracker.observe(calls: [call("read", #"{"path":"/tmp/a"}"#)])
        let observations = tracker.observe(calls: [call("read", #"{"path":"/tmp/b"}"#)])
        #expect(observations.isEmpty)
    }

    @Test func `shouldEmitWarning dedups by key and count`() throws {
        var tracker = ToolLoopTracker()
        _ = tracker.observe(calls: [call("read")])
        let observations = tracker.observe(calls: [call("read")])
        let key = try #require(observations.first?.warningKey)

        let first = tracker.shouldEmitWarning(key: key, count: 2)
        let duplicate = tracker.shouldEmitWarning(key: key, count: 2)
        let escalated = tracker.shouldEmitWarning(key: key, count: 3)
        #expect(first)
        #expect(!duplicate)
        #expect(escalated)
    }

    @Test func `recordExecuted resets veto streak`() {
        var tracker = ToolLoopTracker()
        _ = tracker.observe(calls: [call("read")])
        _ = tracker.observe(calls: [call("read")])
        _ = tracker.observe(calls: [call("read")])
        let firstVeto = tracker.recordVetoed(call("read"))
        #expect(firstVeto == nil)
        tracker.recordExecuted(call("read"))
        _ = tracker.observe(calls: [call("read")])
        _ = tracker.observe(calls: [call("read")])
        _ = tracker.observe(calls: [call("read")])
        let restartedVeto = tracker.recordVetoed(call("read"))
        #expect(restartedVeto == nil, "Veto streak restarted from zero")
    }

    @Test func `identical calls within one turn count once`() {
        var tracker = ToolLoopTracker()
        let observations = tracker.observe(calls: [
            call("read"), call("read"), call("read"), call("read")
        ])
        #expect(observations.isEmpty, "Four identical calls in a single batch are occurrence 1")
    }

    @Test func `threshold of one disables veto stage`() {
        var tracker = ToolLoopTracker(warnThreshold: 2, vetoThreshold: 1, breakerVetoStreak: 5)
        #expect(tracker.observe(calls: [call("read")]).isEmpty)
    }
}
