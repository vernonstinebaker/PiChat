import Foundation

public struct SSEEvent: Sendable, Equatable {
    public var event: String?
    public var data: String

    public init(event: String? = nil, data: String) {
        self.event = event
        self.data = data
    }
}

public struct SSEFramer: Sendable {
    private var event: String?
    private var data = ""

    public init() {}

    public mutating func ingest(line: String) -> SSEEvent? {
        var line = line
        if line.hasSuffix("\r") {
            line.removeLast()
        }
        if line.isEmpty {
            return flush()
        }
        if line.hasPrefix("data:") {
            let value = line.hasPrefix("data: ") ? String(line.dropFirst(6)) : String(line.dropFirst(5))
            if !data.isEmpty {
                data += "\n"
            }
            data += value
        } else if line.hasPrefix("event:") {
            event = line.hasPrefix("event: ") ? String(line.dropFirst(7)) : String(line.dropFirst(6))
                .trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    public mutating func finish() -> SSEEvent? {
        flush()
    }

    private mutating func flush() -> SSEEvent? {
        guard !data.isEmpty || event != nil else { return nil }
        let ev = SSEEvent(event: event, data: data)
        event = nil
        data = ""
        return ev
    }
}

public enum SSESession {
    public static func stream(from data: Data) -> AsyncThrowingStream<SSEEvent, Error> {
        AsyncThrowingStream { continuation in
            guard let text = String(data: data, encoding: .utf8) else {
                continuation.finish()
                return
            }
            var framer = SSEFramer()
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                if let event = framer.ingest(line: String(line)) {
                    continuation.yield(event)
                }
            }
            if let event = framer.finish() {
                continuation.yield(event)
            }
            continuation.finish()
        }
    }
}
