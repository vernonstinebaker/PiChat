import Foundation
@testable import PIChat
import Testing

struct AppStateFactoryTests {
    @MainActor
    @Test func migratesLegacyProviderURLIntoDefaultProfile() {
        let defaults = UserDefaults.standard
        let previousBaseURL = defaults.object(forKey: "providerBaseURL")
        let previousProfiles = defaults.object(forKey: "providerProfiles")
        let previousSelected = defaults.object(forKey: "selectedProviderProfileID")
        let previousLastUsed = defaults.object(forKey: "lastUsedProviderProfileID")

        defer {
            restore(defaults, value: previousBaseURL, key: "providerBaseURL")
            restore(defaults, value: previousProfiles, key: "providerProfiles")
            restore(defaults, value: previousSelected, key: "selectedProviderProfileID")
            restore(defaults, value: previousLastUsed, key: "lastUsedProviderProfileID")
        }

        defaults.set("http://127.0.0.1:5801", forKey: "providerBaseURL")
        defaults.removeObject(forKey: "providerProfiles")
        defaults.removeObject(forKey: "selectedProviderProfileID")
        defaults.removeObject(forKey: "lastUsedProviderProfileID")

        let state = AppState()

        #expect(state.providerProfiles.count == 1)
        #expect(state.providerProfiles[0].name == "Local Server")
        #expect(state.providerProfiles[0].baseURL == "http://127.0.0.1:5801")
        #expect(state.selectedProviderProfileID == state.providerProfiles[0].id)
        #expect(state.lastUsedProviderProfileID == state.providerProfiles[0].id)
    }

    @MainActor
    @Test func makeAgentProviderReturnsCorrectType() {
        let state = AppState()
        state.providerProfiles = [
            ProviderProfile(
                id: "local",
                name: "Local Server",
                kind: .openAICompatible,
                baseURL: "http://127.0.0.1:5801"
            )
        ]
        state.selectedProviderProfileID = "local"
        let provider = state.makeAgentProvider(for: "test-model")
        #expect(provider.name == "Local Server")
        #expect(provider.modelID == "test-model")
        #expect(provider.api == "openai-completions")
    }

    @MainActor
    @Test func newSessionUsesLastUsedProviderWhenMultipleProfilesExist() {
        let state = AppState()
        state.providerProfiles = [
            ProviderProfile(
                id: "local",
                name: "Local Server",
                kind: .openAICompatible,
                baseURL: "http://127.0.0.1:5801"
            ),
            ProviderProfile(
                id: "remote",
                name: "Remote",
                kind: .openAICompatible,
                baseURL: "https://example.com/v1"
            )
        ]
        state.lastUsedProviderProfileID = "remote"

        state.newSession()

        #expect(state.selectedSession?.viewModel.selectedProviderID == "remote")
    }

    @MainActor
    @Test func newSessionUsesOnlyProviderWhenSingleProfileExists() {
        let state = AppState()
        state.providerProfiles = [
            ProviderProfile(
                id: "local",
                name: "Local Server",
                kind: .openAICompatible,
                baseURL: "http://127.0.0.1:5801"
            )
        ]
        state.lastUsedProviderProfileID = nil

        state.newSession()

        #expect(state.selectedSession?.viewModel.selectedProviderID == "local")
    }

    @MainActor
    @Test func makeAgentProviderUsesSessionProviderProfile() {
        let state = AppState()
        state.providerProfiles = [
            ProviderProfile(
                id: "local",
                name: "Local Server",
                kind: .openAICompatible,
                baseURL: "http://127.0.0.1:5801"
            ),
            ProviderProfile(
                id: "remote",
                name: "Remote",
                kind: .openAICompatible,
                baseURL: "https://example.com/v1"
            )
        ]
        let session = AgentSession(title: "Remote Session")
        session.viewModel.selectedProviderID = "remote"

        let provider = state.makeAgentProvider(for: "test-model", session: session)

        #expect(provider.name == "Remote")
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

private func restore(_ defaults: UserDefaults, value: Any?, key: String) {
    if let value {
        defaults.set(value, forKey: key)
    } else {
        defaults.removeObject(forKey: key)
    }
}
