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
}
