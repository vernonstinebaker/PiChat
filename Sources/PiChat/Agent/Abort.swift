import Foundation
import os.log
import Synchronization

private let abortSignalLog = Logger(subsystem: "plus.agility.PiChat", category: "AbortSignal")

public final class AbortSignal: Sendable {
    private let aborted = LockedValue(false)
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    public init() {
        var cont: AsyncStream<Void>.Continuation?
        stream = AsyncStream { cont = $0 }
        continuation = cont!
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

    public func wait() async {
        if isAborted {
            abortSignalLog.debug("AbortSignal.wait() returning immediately (already aborted)")
            return
        }
        for await _ in stream {
            abortSignalLog.debug("AbortSignal.wait() woke from stream yield")
            return
        }
        abortSignalLog.warning("AbortSignal.wait() exited because stream finished (no abort called)")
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
