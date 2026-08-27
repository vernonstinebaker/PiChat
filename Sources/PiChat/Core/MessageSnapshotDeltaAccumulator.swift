import Foundation

public struct MessageSnapshotDelta: Equatable, Sendable {
    public let text: String
    public let thinking: String

    public init(text: String = "", thinking: String = "") {
        self.text = text
        self.thinking = thinking
    }
}

public struct MessageSnapshotDeltaAccumulator: Sendable {
    private var snapshots: [UUID: MessageSnapshotDelta] = [:]

    public init() {}

    public mutating func delta(for message: Message) -> MessageSnapshotDelta {
        let snapshot = MessageSnapshotDelta(
            text: message.contentText,
            thinking: message.content.compactMap { block in
                guard case let .thinking(content) = block else { return nil }
                return content.thinking
            }.joined(separator: "\n")
        )
        let previous = snapshots[message.id] ?? MessageSnapshotDelta()
        snapshots[message.id] = snapshot
        return MessageSnapshotDelta(
            text: appendedText(in: snapshot.text, after: previous.text),
            thinking: appendedText(in: snapshot.thinking, after: previous.thinking)
        )
    }

    public mutating func reset(for messageID: UUID) {
        snapshots.removeValue(forKey: messageID)
    }

    public mutating func remove(for messageID: UUID) {
        snapshots.removeValue(forKey: messageID)
    }

    private func appendedText(in snapshot: String, after previous: String) -> String {
        guard snapshot.hasPrefix(previous) else { return snapshot }
        return String(snapshot.dropFirst(previous.count))
    }
}
