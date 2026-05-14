import Foundation
import os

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
        if !aborted.exchange(true) {
            continuation.yield(())
        }
    }

    public func wait() async {
        if isAborted { return }
        for await _ in stream {
            return
        }
    }
}

private final class LockedValue<T: Sendable>: Sendable {
    private let lock: OSAllocatedUnfairLock<T>

    init(_ value: T) {
        lock = OSAllocatedUnfairLock(initialState: value)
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
