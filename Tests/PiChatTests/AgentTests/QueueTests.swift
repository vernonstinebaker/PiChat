import Foundation
@testable import PiChat
import Testing

struct QueueTests {
    @Test func `push and pop steering`() {
        var queue = MessageQueue()
        let m1 = Message(role: .user, content: [.text(TextContent(text: "Hello"))])
        queue.pushSteering(m1)
        let popped = queue.popSteering()
        #expect(popped.count == 1)
        #expect(popped[0].content == m1.content)
    }

    @Test func `push and pop follow up`() {
        var queue = MessageQueue()
        let m1 = Message(role: .user, content: [.text(TextContent(text: "World"))])
        queue.pushFollowUp(m1)
        let popped = queue.popFollowUp()
        #expect(popped.count == 1)
        #expect(popped[0].content == m1.content)
    }

    @Test func `mode all returns all`() {
        var queue = MessageQueue(steeringMode: .all, followUpMode: .all)
        queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "A"))]))
        queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "B"))]))
        let popped = queue.popSteering()
        #expect(popped.count == 2)
    }

    @Test func `mode one at A time returns one`() {
        var queue = MessageQueue(steeringMode: .oneAtATime, followUpMode: .oneAtATime)
        queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "A"))]))
        queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "B"))]))
        let popped = queue.popSteering()
        #expect(popped.count == 1)
        #expect(popped[0].content.first == .text(TextContent(text: "A")))
    }

    @Test func `max size enforced`() {
        var queue = MessageQueue()
        for i in 0 ..< 120 {
            queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "\(i)"))]))
        }
        #expect(queue.pendingCount == 100)
    }

    @Test func `overflow handler fires for steering`() {
        let warnings = WarningCollector()
        var queue = MessageQueue(capacity: 3, onOverflow: { warnings.add($0) })
        for i in 0 ..< 5 {
            queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "\(i)"))]))
        }
        #expect(warnings.count == 2)
        #expect(warnings.allSatisfy { $0.contains("steering queue overflow") })
    }

    @Test func `overflow handler fires for follow up`() {
        let warnings = WarningCollector()
        var queue = MessageQueue(capacity: 2, onOverflow: { warnings.add($0) })
        for i in 0 ..< 4 {
            queue.pushFollowUp(Message(role: .user, content: [.text(TextContent(text: "\(i)"))]))
        }
        #expect(warnings.count == 2)
        #expect(warnings.allSatisfy { $0.contains("follow-up queue overflow") })
    }

    @Test func `empty queue returns empty`() {
        var queue = MessageQueue()
        #expect(queue.popSteering().isEmpty)
        #expect(queue.popFollowUp().isEmpty)
    }

    @Test func `steering and follow up are separate`() {
        var queue = MessageQueue()
        queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "S"))]))
        queue.pushFollowUp(Message(role: .user, content: [.text(TextContent(text: "F"))]))
        #expect(queue.popSteering().count == 1)
        #expect(queue.popFollowUp().count == 1)
    }

    @Test func `mode change affects delivery`() {
        var queue = MessageQueue(steeringMode: .all, followUpMode: .all)
        queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "A"))]))
        queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "B"))]))
        queue.steeringMode = .oneAtATime
        #expect(queue.popSteering().count == 1)
    }

    @Test func `delivery mode raw values`() {
        #expect(DeliveryMode.all.rawValue == "all")
        #expect(DeliveryMode.oneAtATime.rawValue == "oneAtATime")
    }

    @Test func `config max iterations default`() {
        let config = AgentConfig()
        #expect(config.maxToolIterations == 50)
    }

    @Test func `config custom values`() {
        let config = AgentConfig(
            systemPrompt: "Be concise",
            maxToolIterations: 10
        )
        #expect(config.systemPrompt == "Be concise")
        #expect(config.maxToolIterations == 10)
    }
}

// MARK: - Helpers

private final class WarningCollector: @unchecked Sendable {
    private var warnings: [String] = []
    private let lock = NSLock()

    func add(_ warning: String) {
        lock.lock()
        warnings.append(warning)
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return warnings.count
    }

    func allSatisfy(_ predicate: (String) -> Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return warnings.allSatisfy(predicate)
    }
}
