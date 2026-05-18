import Foundation
@testable import PIChat
import Testing

struct AppStateFactoryTests {
    @MainActor
    @Test func makeAgentProviderReturnsCorrectType() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        let provider = state.makeAgentProvider(for: "test-model")
        #expect(provider.name == "local")
        #expect(provider.modelID == "test-model")
        #expect(provider.api == "openai-completions")
    }

    @MainActor
    @Test func makeAgentViewModelCreatesViewModel() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        let vm = state.makeAgentViewModel(for: "gpt-4")
        #expect(vm.messages.isEmpty)
        #expect(!vm.isStreaming)
    }

    @MainActor
    @Test func hasModelNameReturnsFalseWhenEmpty() {
        let state = AppState()
        state.modelName = ""
        UserDefaults.standard.removeObject(forKey: "lastSelectedModel")
        #expect(!state.hasModelName)
    }

    @MainActor
    @Test func makeAgentViewModelHydratesFromLegacySessionAndSyncsBack() {
        let state = AppState()
        let session = AgentSession(title: "Legacy")
        session.viewModel.selectedModel = "test-model"
        session.viewModel.messages = [
            ChatMessage(role: "user", content: "hello"),
            ChatMessage(role: "assistant", content: "world", reasoningContent: "thinking")
        ]

        let vm = state.makeAgentViewModel(for: session)

        #expect(vm.modelID == "test-model")
        #expect(vm.messages.count == 2)
        #expect(vm.messages[0].role == .user)
        #expect(vm.messages[0].contentText == "hello")
        #expect(vm.messages[1].role == .assistant)
        #expect(vm.messages[1].contentText == "world")

        vm.restoreSession(
            id: session.id,
            messages: [
                Message(role: .user, content: [.text(TextContent(text: "updated"))]),
                Message(
                    role: .assistant,
                    content: [
                        .thinking(ThinkingContent(thinking: "revised reasoning")),
                        .text(TextContent(text: "updated response"))
                    ]
                )
            ]
        )

        state.syncLegacySession(session, from: vm)

        defer { SessionStore.delete(session.id) }

        #expect(session.viewModel.selectedModel == "test-model")
        #expect(session.viewModel.messages.count == 2)
        #expect(session.viewModel.messages[0].content == "updated")
        #expect(session.viewModel.messages[1].content == "updated response")
        #expect(session.viewModel.messages[1].reasoningContent == "revised reasoning")
    }

    @MainActor
    @Test func agentSystemPromptIncludesProjectContextAndCompatibilityInstruction() {
        let state = AppState()
        state.projectFolderURL = URL(fileURLWithPath: "/tmp/MyProject")

        // Use a non-reasoning model; Qwen3.x has native reasoning_content and
        // intentionally receives no <think> compatibility hint.
        let prompt = state.agentSystemPrompt(for: "meta-llama/Llama-3-8B-Instruct")

        #expect(prompt.contains("Selected project folder: /tmp/MyProject"))
        #expect(prompt.contains("Use this folder as the default project context"))
        #expect(!prompt.contains("Project files:"))
        #expect(prompt.contains("<think>brief reasoning</think>"))
    }
}
