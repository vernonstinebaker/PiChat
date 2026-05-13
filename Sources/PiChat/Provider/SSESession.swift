import Foundation

public struct SSEEvent: Sendable, Equatable {
    public var event: String?
    public var data: String
    public var id: String?

    public init(event: String? = nil, data: String, id: String? = nil) {
        self.event = event
        self.data = data
        self.id = id
    }
}

public enum SSESession {
    public static func stream(from data: Data) -> AsyncThrowingStream<SSEEvent, Error> {
        AsyncThrowingStream { continuation in
            guard let text = String(data: data, encoding: .utf8) else {
                continuation.finish()
                return
            }
            var currentEvent: String?
            var currentData = ""
            var currentID: String?

            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                let lineStr = String(line)
                if lineStr.isEmpty {
                    if !currentData.isEmpty || currentEvent != nil {
                        continuation.yield(SSEEvent(
                            event: currentEvent,
                            data: currentData.hasSuffix("\n") ? String(currentData.dropLast()) : currentData,
                            id: currentID
                        ))
                    }
                    currentEvent = nil
                    currentData = ""
                    currentID = nil
                    continue
                }

                if lineStr.hasPrefix("data: ") {
                    let value = String(lineStr.dropFirst(6))
                    currentData += value + "\n"
                } else if lineStr.hasPrefix("event: ") {
                    currentEvent = String(lineStr.dropFirst(7))
                } else if lineStr.hasPrefix("id: ") {
                    currentID = String(lineStr.dropFirst(4))
                }
            }

            if !currentData.isEmpty || currentEvent != nil {
                continuation.yield(SSEEvent(
                    event: currentEvent,
                    data: currentData.hasSuffix("\n") ? String(currentData.dropLast()) : currentData,
                    id: currentID
                ))
            }

            continuation.finish()
        }
    }
}
