import Foundation
@testable import PiChat
import Testing

struct MessageSnapshotDeltaAccumulatorTests {
    @Test func `emits only text and thinking appended since the previous snapshot`() {
        let id = UUID()
        var accumulator = MessageSnapshotDeltaAccumulator()

        let first = accumulator.delta(for: Message(
            id: id,
            role: .assistant,
            content: [
                .thinking(ThinkingContent(thinking: "I will inspect ")),
                .text(TextContent(text: "Hello"))
            ]
        ))
        let second = accumulator.delta(for: Message(
            id: id,
            role: .assistant,
            content: [
                .thinking(ThinkingContent(thinking: "I will inspect files.")),
                .text(TextContent(text: "Hello, world"))
            ]
        ))

        #expect(first == MessageSnapshotDelta(text: "Hello", thinking: "I will inspect "))
        #expect(second == MessageSnapshotDelta(text: ", world", thinking: "files."))
    }

    @Test func `resets an individual message before a new stream attempt`() {
        let id = UUID()
        var accumulator = MessageSnapshotDeltaAccumulator()
        let message = Message(id: id, role: .assistant, content: [.text(TextContent(text: "Hello"))])

        _ = accumulator.delta(for: message)
        accumulator.reset(for: id)
        let retried = accumulator.delta(for: message)

        #expect(retried.text == "Hello")
    }
}
