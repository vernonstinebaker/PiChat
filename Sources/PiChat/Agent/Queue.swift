import Foundation

public enum DeliveryMode: String, Sendable {
    case all
    case oneAtATime
}

public struct MessageQueue: Sendable {
    public var steeringMode: DeliveryMode
    public var followUpMode: DeliveryMode
    public var capacity: Int

    private var steering: [Message] = []
    private var followUp: [Message] = []

    public init(
        steeringMode: DeliveryMode = .oneAtATime,
        followUpMode: DeliveryMode = .oneAtATime,
        capacity: Int = 100
    ) {
        self.steeringMode = steeringMode
        self.followUpMode = followUpMode
        self.capacity = capacity
    }

    public var pendingCount: Int {
        steering.count + followUp.count
    }

    public mutating func pushSteering(_ message: Message) {
        if steering.count >= capacity {
            steering.removeFirst()
        }
        steering.append(message)
    }

    public mutating func pushFollowUp(_ message: Message) {
        if followUp.count >= capacity {
            followUp.removeFirst()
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
