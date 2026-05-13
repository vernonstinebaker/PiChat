import Foundation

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

private final class LockedValue<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T

    init(_ value: T) {
        _value = value
    }

    var value: T {
        lock.withLock { _value }
    }

    func exchange(_ newValue: T) -> T {
        lock.withLock {
            let old = _value
            _value = newValue
            return old
        }
    }
}
