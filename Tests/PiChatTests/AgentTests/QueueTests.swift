import Foundation
@testable import PIChat
import Testing

struct QueueTests {
    @Test func pushAndPopSteering() {
        var queue = MessageQueue()
        let m1 = Message(role: .user, content: [.text(TextContent(text: "Hello"))])
        queue.pushSteering(m1)
        let popped = queue.popSteering()
        #expect(popped.count == 1)
        #expect(popped[0].content == m1.content)
    }

    @Test func pushAndPopFollowUp() {
        var queue = MessageQueue()
        let m1 = Message(role: .user, content: [.text(TextContent(text: "World"))])
        queue.pushFollowUp(m1)
        let popped = queue.popFollowUp()
        #expect(popped.count == 1)
        #expect(popped[0].content == m1.content)
    }

    @Test func modeAllReturnsAll() {
        var queue = MessageQueue(steeringMode: .all, followUpMode: .all)
        queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "A"))]))
        queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "B"))]))
        let popped = queue.popSteering()
        #expect(popped.count == 2)
    }

    @Test func modeOneAtATimeReturnsOne() {
        var queue = MessageQueue(steeringMode: .oneAtATime, followUpMode: .oneAtATime)
        queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "A"))]))
        queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "B"))]))
        let popped = queue.popSteering()
        #expect(popped.count == 1)
        #expect(popped[0].content.first == .text(TextContent(text: "A")))
    }

    @Test func maxSizeEnforced() {
        var queue = MessageQueue()
        for i in 0 ..< 120 {
            queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "\(i)"))]))
        }
        #expect(queue.pendingCount == 100)
    }

    @Test func emptyQueueReturnsEmpty() {
        var queue = MessageQueue()
        #expect(queue.popSteering().isEmpty)
        #expect(queue.popFollowUp().isEmpty)
    }

    @Test func steeringAndFollowUpAreSeparate() {
        var queue = MessageQueue()
        queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "S"))]))
        queue.pushFollowUp(Message(role: .user, content: [.text(TextContent(text: "F"))]))
        #expect(queue.popSteering().count == 1)
        #expect(queue.popFollowUp().count == 1)
    }

    @Test func modeChangeAffectsDelivery() {
        var queue = MessageQueue(steeringMode: .all, followUpMode: .all)
        queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "A"))]))
        queue.pushSteering(Message(role: .user, content: [.text(TextContent(text: "B"))]))
        queue.steeringMode = .oneAtATime
        #expect(queue.popSteering().count == 1)
    }

    @Test func deliveryModeRawValues() {
        #expect(DeliveryMode.all.rawValue == "all")
        #expect(DeliveryMode.oneAtATime.rawValue == "oneAtATime")
    }

    @Test func configMaxIterationsDefault() {
        let config = AgentConfig()
        #expect(config.maxToolIterations == 50)
    }

    @Test func configCustomValues() {
        let config = AgentConfig(
            systemPrompt: "Be concise",
            maxToolIterations: 10
        )
        #expect(config.systemPrompt == "Be concise")
        #expect(config.maxToolIterations == 10)
    }
}
