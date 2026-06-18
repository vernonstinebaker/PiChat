import Foundation
@testable import PiChat
import Testing

struct AgentViewModelPersistenceTests {
    @MainActor
    private func makeViewModel() -> AgentViewModel {
        let provider = UITestProvider(modelID: "test-model")
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: []),
            config: AgentConfig(systemPrompt: "", temperature: 0.7, maxTokens: 8192)
        )
        return AgentViewModel(
            agent: agent,
            systemPrompt: "",
            temperature: 0.7,
            maxTokens: 8192,
            providerProfileID: ""
        )
    }

    @MainActor
    @Test func `intermediate save triggered after five tool calls`() {
        let vm = makeViewModel()
        var saveCount = 0
        vm.onIntermediateSave = { _ in saveCount += 1 }

        for i in 1 ... 5 {
            let event = AgentEvent.toolExecutionEnd(
                toolCallID: "call_\(i)",
                toolName: "read",
                result: .success("ok")
            )
            vm.handleEvent(event)
        }

        #expect(saveCount == 1)
    }

    @MainActor
    @Test func `intermediate save triggered immediately for write tool`() {
        let vm = makeViewModel()
        var saveCount = 0
        vm.onIntermediateSave = { _ in saveCount += 1 }

        let event = AgentEvent.toolExecutionEnd(
            toolCallID: "call_1",
            toolName: "write",
            result: .success("written")
        )
        vm.handleEvent(event)

        #expect(saveCount == 1)
    }

    @MainActor
    @Test func `intermediate save triggered immediately for edit tool`() {
        let vm = makeViewModel()
        var saveCount = 0
        vm.onIntermediateSave = { _ in saveCount += 1 }

        let event = AgentEvent.toolExecutionEnd(
            toolCallID: "call_1",
            toolName: "edit",
            result: .success("edited")
        )
        vm.handleEvent(event)

        #expect(saveCount == 1)
    }

    @MainActor
    @Test func `intermediate save triggered immediately for shell tool`() {
        let vm = makeViewModel()
        var saveCount = 0
        vm.onIntermediateSave = { _ in saveCount += 1 }

        let event = AgentEvent.toolExecutionEnd(
            toolCallID: "call_1",
            toolName: "shell",
            result: .success("executed")
        )
        vm.handleEvent(event)

        #expect(saveCount == 1)
    }

    @MainActor
    @Test func `intermediate save not triggered for non critical tools before threshold`() {
        let vm = makeViewModel()
        var saveCount = 0
        vm.onIntermediateSave = { _ in saveCount += 1 }

        for i in 1 ... 4 {
            let event = AgentEvent.toolExecutionEnd(
                toolCallID: "call_\(i)",
                toolName: "read",
                result: .success("ok")
            )
            vm.handleEvent(event)
        }

        #expect(saveCount == 0)
    }
}
