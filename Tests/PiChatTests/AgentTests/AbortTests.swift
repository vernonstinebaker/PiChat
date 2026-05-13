import Foundation
@testable import PIChat
import Testing

struct AbortTests {
    @Test func abortInitiallyNotAborted() {
        let signal = AbortSignal()
        #expect(!signal.isAborted)
    }

    @Test func abortSetsFlag() {
        let signal = AbortSignal()
        signal.abort()
        #expect(signal.isAborted)
    }

    @Test func abortMultipleTimesNoCrash() {
        let signal = AbortSignal()
        signal.abort()
        signal.abort()
        signal.abort()
        #expect(signal.isAborted)
    }

    @Test func abortNotifiesWaiters() async {
        let signal = AbortSignal()
        Task {
            try? await Task.sleep(nanoseconds: 10_000_000)
            signal.abort()
        }
        await signal.wait()
        #expect(signal.isAborted)
    }

    @Test func waitReturnsImmediatelyIfAlreadyAborted() async {
        let signal = AbortSignal()
        signal.abort()
        await signal.wait()
        #expect(signal.isAborted)
    }

    @Test func waitDoesNotBlockWhenNotAborted() async {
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
