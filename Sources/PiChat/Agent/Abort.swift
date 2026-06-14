import Foundation
import os.log
import Synchronization

private let abortSignalLog = Logger(subsystem: "plus.agility.PiChat", category: "AbortSignal")

/// A one-shot signal that lets one part of the system request cancellation and
/// another part await that request.
///
/// Implemented on top of `AsyncStream` so multiple waiters can be woken safely.
/// Because the stream finishes when this object is deallocated, `wait()` reports
/// whether it returned because `abort()` was actually fired (`true`) or because
/// the signal disappeared (`false`). Callers that cancel work based on the signal
/// should only do so when the result is `true`.
public final class AbortSignal: Sendable {
    private let aborted = LockedValue(false)
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    public init() {
        var cont: AsyncStream<Void>.Continuation?
        stream = AsyncStream { cont = $0 }
        continuation = cont!
    }

    deinit {
        abortSignalLog.debug("AbortSignal deinit")
    }

    public var isAborted: Bool {
        aborted.value
    }

    public func abort() {
        abortSignalLog.debug("AbortSignal.abort() called")
        if !aborted.exchange(true) {
            continuation.yield(())
        }
    }

    /// Waits for an abort signal.
    /// - Returns: `true` if `abort()` was called, `false` if the signal was
    ///   deallocated before an abort occurred.
    @discardableResult
    public func wait() async -> Bool {
        if isAborted {
            abortSignalLog.debug("AbortSignal.wait() returning immediately (already aborted)")
            return true
        }
        for await _ in stream {
            abortSignalLog.debug("AbortSignal.wait() woke from stream yield")
            return true
        }
        abortSignalLog.warning("AbortSignal.wait() exited because stream finished (no abort called)")
        return false
    }
}

private final class LockedValue<T: Sendable>: Sendable {
    private let lock: Mutex<T>

    init(_ value: T) {
        lock = Mutex(value)
    }

    var value: T {
        lock.withLock { $0 }
    }

    func exchange(_ newValue: T) -> T {
        lock.withLock { state in
            let old = state
            state = newValue
            return old
        }
    }
}
