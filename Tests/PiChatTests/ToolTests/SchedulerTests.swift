import Foundation
@testable import PiChat
import Testing

struct SchedulerTests {
    @Test func `single read batch`() {
        let scheduler = ToolScheduler()
        let calls = [
            makeCall(name: "read", args: "{}"),
            makeCall(name: "read", args: "{}")
        ]
        let batches = scheduler.planBatches(calls)
        #expect(batches.count == 1)
        #expect(batches[0].count == 2)
    }

    @Test func `read and write separate batches`() {
        let scheduler = ToolScheduler()
        let calls = [
            makeCall(name: "read", args: "{}"),
            makeCall(name: "write", args: "{}")
        ]
        let batches = scheduler.planBatches(calls)
        #expect(batches.count == 2)
        #expect(batches[0].count == 1)
        #expect(batches[1].count == 1)
    }

    @Test func `write and write serialized`() {
        let scheduler = ToolScheduler()
        let calls = [
            makeCall(name: "write", args: "{}"),
            makeCall(name: "write", args: "{}")
        ]
        let batches = scheduler.planBatches(calls)
        #expect(batches.count == 2)
    }

    @Test func `mixed effects grouped`() {
        let scheduler = ToolScheduler()
        let calls = [
            makeCall(name: "read", args: "{}"),
            makeCall(name: "read", args: "{}"),
            makeCall(name: "write", args: "{}"),
            makeCall(name: "read", args: "{}")
        ]
        let batches = scheduler.planBatches(calls)
        #expect(batches.count == 3)
        #expect(batches[0].count == 2)
        #expect(batches[1].count == 1)
        #expect(batches[2].count == 1)
    }

    @Test func `unknown mcp reads batch together`() {
        let scheduler = ToolScheduler()
        let batches = scheduler.planBatches([
            makeCall(name: "vk__list_projects", args: "{}"),
            makeCall(name: "docs__search", args: "{}")
        ])
        #expect(batches.count == 1)
        #expect(batches[0].count == 2)
    }

    @Test func `empty calls`() {
        let scheduler = ToolScheduler()
        let batches = scheduler.planBatches([])
        #expect(batches.isEmpty)
    }

    @Test func `single call`() {
        let scheduler = ToolScheduler()
        let batches = scheduler.planBatches([makeCall(name: "read", args: "{}")])
        #expect(batches.count == 1)
        #expect(batches[0].count == 1)
    }

    @Test func `process effects are barriers`() {
        let scheduler = ToolScheduler()
        let calls = [
            makeCall(name: "bash", args: "{}"),
            makeCall(name: "read", args: "{}")
        ]
        let batches = scheduler.planBatches(calls)
        #expect(batches.count == 2)
    }

    @Test func `parallel sub agents grouped in same batch`() {
        let scheduler = ToolScheduler()
        let calls = [
            makeCall(name: "delegate_to_agent", args: #"{"agentName":"reviewer","task":"Review A"}"#),
            makeCall(name: "delegate_to_agent", args: #"{"agentName":"coder","task":"Code B"}"#)
        ]
        let batches = scheduler.planBatches(calls)
        #expect(batches.count == 1)
        #expect(batches[0].count == 2)
    }
}

// MARK: - Helpers

private func makeCall(name: String, args: String) -> ToolCall {
    ToolCall(id: UUID().uuidString, name: name, argumentsJSON: args)
}
