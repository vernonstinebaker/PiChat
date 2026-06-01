import Foundation

public enum DeliveryMode: String, Sendable {
    case all
    case oneAtATime
}

public struct MessageQueue: Sendable {
    public var steeringMode: DeliveryMode
    public var followUpMode: DeliveryMode
    public var capacity: Int

    /// Optional callback invoked when a message is dropped due to queue overflow.
    public var onOverflow: (@Sendable (String) -> Void)?

    private var steering: [Message] = []
    private var followUp: [Message] = []

    public init(
        steeringMode: DeliveryMode = .oneAtATime,
        followUpMode: DeliveryMode = .oneAtATime,
        capacity: Int = 100,
        onOverflow: (@Sendable (String) -> Void)? = nil
    ) {
        self.steeringMode = steeringMode
        self.followUpMode = followUpMode
        self.capacity = capacity
        self.onOverflow = onOverflow
    }

    public var pendingCount: Int {
        steering.count + followUp.count
    }

    public mutating func pushSteering(_ message: Message) {
        if steering.count >= capacity {
            steering.removeFirst()
            onOverflow?("steering queue overflow (capacity \(capacity)); dropped oldest message")
        }
        steering.append(message)
    }

    public mutating func pushFollowUp(_ message: Message) {
        if followUp.count >= capacity {
            followUp.removeFirst()
            onOverflow?("follow-up queue overflow (capacity \(capacity)); dropped oldest message")
        }
        followUp.append(message)
    }

    public mutating func popSteering() -> [Message] {
        switch steeringMode {
        case .all:
            let result = steering
            steering.removeAll()
            return result
        case .oneAtATime:
            guard !steering.isEmpty else { return [] }
            return [steering.removeFirst()]
        }
    }

    public mutating func popFollowUp() -> [Message] {
        switch followUpMode {
        case .all:
            let result = followUp
            followUp.removeAll()
            return result
        case .oneAtATime:
            guard !followUp.isEmpty else { return [] }
            return [followUp.removeFirst()]
        }
    }
}
