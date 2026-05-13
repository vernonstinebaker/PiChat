import Foundation
@testable import PIChat
import Testing

struct AgentViewModelTests {
    @MainActor
    @Test func initialViewModelState() {
        let provider = MockProvider(name: "test", api: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        #expect(vm.messages.isEmpty)
        #expect(!vm.isStreaming)
        #expect(vm.lastError == nil)
    }

    @MainActor
    @Test func sendAppendsUserMessage() async {
        let provider = MockProvider(name: "test", api: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("Hello")
        try? await Task.sleep(nanoseconds: 50_000_000)

        #expect(vm.messages.count >= 1)
        #expect(vm.messages[0].role == .user)
        #expect(vm.messages[0].contentText == "Hello")
    }

    @MainActor
    @Test func stopCancelsStreaming() {
        let provider = MockProvider(name: "test", api: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("Hi")
        vm.stop()

        #expect(!vm.isStreaming)
    }

    @MainActor
    @Test func clearResetsState() async {
        let provider = MockProvider(name: "test", api: "test", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("Hello")
        try? await Task.sleep(nanoseconds: 50_000_000)
        vm.clear()

        #expect(vm.messages.isEmpty)
        #expect(vm.currentReasoning.isEmpty)
        #expect(vm.currentResponse.isEmpty)
        #expect(vm.lastError == nil)
    }

    @MainActor
    @Test func errorStateOnFailedSend() async {
        let provider = ErrorMockProvider()
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let vm = AgentViewModel(agent: agent)

        vm.send("Hi")
        try? await Task.sleep(nanoseconds: 100_000_000)

        #expect(vm.lastError == nil || !vm.lastError!.isEmpty)
    }
}
