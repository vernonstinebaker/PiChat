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
    @Test func makeProviderUsesSessionProviderProfileAndAuthToken() {
        let credentials = InMemoryCredentialStore(tokens: ["remote": "secret-token"])
        let state = AppState(credentialStore: credentials)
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

        let provider = state.makeProvider(for: session) as? OpenAICompatibleProvider

        #expect(provider?.baseURL.absoluteString == "https://example.com/v1")
        #expect(provider?.authToken == "secret-token")
    }

    @MainActor
    @Test func selectProviderProfileUpdatesSessionAndLastUsed() {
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
        let session = AgentSession(title: "Session")
        session.viewModel.selectedProviderID = "local"

        state.selectProviderProfile("remote", for: session)

        #expect(session.viewModel.selectedProviderID == "remote")
        #expect(state.selectedProviderProfileID == "remote")
        #expect(state.lastUsedProviderProfileID == "remote")
    }

    @MainActor
    @Test func saveProviderProfileStoresAuthToken() {
        let credentials = InMemoryCredentialStore()
        let state = AppState(credentialStore: credentials)

        let profile = ProviderProfile(
            id: "remote",
            name: "Remote",
            kind: .openAICompatible,
            baseURL: "https://example.com/v1"
        )

        state.saveProviderProfile(profile, authToken: "secret-token")

        #expect(state.providerProfiles.contains(where: { $0.id == "remote" }))
        #expect(state.authToken(for: "remote") == "secret-token")
        #expect(state.selectedProviderProfileID == "remote")
    }

    @MainActor
    @Test func deleteProviderProfileReassignsSessionsAndClearsToken() {
        let credentials = InMemoryCredentialStore(tokens: ["remote": "secret-token"])
        let state = AppState(credentialStore: credentials)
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
        state.selectedProviderProfileID = "remote"
        state.lastUsedProviderProfileID = "remote"

        let session = AgentSession(title: "Session")
        session.viewModel.selectedProviderID = "remote"
        state.sessions = [session]
        state.selectedSession = session
        _ = state.agentViewModel(for: session)

        let deleted = state.deleteProviderProfile("remote")

        #expect(deleted)
        #expect(state.providerProfiles.count == 1)
        #expect(state.providerProfiles[0].id == "local")
        #expect(state.authToken(for: "remote") == nil)
        #expect(session.viewModel.selectedProviderID == "local")
        #expect(state.agentViewModels[session.id]?.providerProfileID == "local")
        #expect(state.selectedProviderProfileID == "local")
        #expect(state.lastUsedProviderProfileID == "local")
    }

    @MainActor
    @Test func deleteProviderProfileKeepsLastRemainingProfile() {
        let state = AppState()
        state.providerProfiles = [
            ProviderProfile(
                id: "local",
                name: "Local Server",
                kind: .openAICompatible,
                baseURL: "http://127.0.0.1:5801"
            )
        ]

        let deleted = state.deleteProviderProfile("local")

        #expect(!deleted)
        #expect(state.providerProfiles.count == 1)
        #expect(state.providerProfiles[0].id == "local")
    }

    @MainActor
    @Test func selectProviderProfileRebuildsCachedViewModelPreservingState() {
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

        let session = AgentSession(title: "Session")
        session.viewModel.selectedProviderID = "local"
        session.viewModel.selectedModel = "test-model"
        state.sessions = [session]
        state.selectedSession = session

        let original = state.agentViewModel(for: session)
        original.temperature = 0.3
        original.maxTokens = 4096
        original.systemPrompt = "Custom prompt"
        original.restoreSession(
            id: session.id,
            messages: [Message(role: .user, content: [.text(TextContent(text: "hello"))])]
        )

        state.selectProviderProfile("remote", for: session)

        let rebuilt = state.agentViewModels[session.id]
        #expect(rebuilt != nil)
        #expect(rebuilt !== original)
        #expect(rebuilt?.providerProfileID == "remote")
        #expect(rebuilt?.messages.count == 1)
        #expect(rebuilt?.messages.first?.contentText == "hello")
        #expect(rebuilt?.temperature == 0.3)
        #expect(rebuilt?.maxTokens == 4096)
        #expect(rebuilt?.systemPrompt == "Custom prompt")
    }

    @MainActor
    @Test func preferredModelIDReturnsCurrentModelWhenAvailable() {
        let state = AppState()

        let preferred = state.preferredModelID(
            for: ModelCatalog(local: ["local-a", "local-b"], remote: ["remote-a"]),
            currentModelID: "remote-a"
        )

        #expect(preferred == "remote-a")
    }

    @MainActor
    @Test func preferredModelIDFallsBackToFavoriteThenLocalThenRemote() {
        let state = AppState()
        state.modelPreferences.toggleFavorite(modelID: "remote-favorite")
        defer { state.modelPreferences.toggleFavorite(modelID: "remote-favorite") }

        let favoritePreferred = state.preferredModelID(
            for: ModelCatalog(local: ["local-a"], remote: ["remote-favorite"]),
            currentModelID: "stale-model"
        )
        #expect(favoritePreferred == "remote-favorite")

        let localPreferred = state.preferredModelID(
            for: ModelCatalog(local: ["local-a"], remote: ["remote-a"]),
            currentModelID: "stale-model"
        )
        #expect(localPreferred == "local-a")

        let remotePreferred = state.preferredModelID(
            for: ModelCatalog(local: [], remote: ["remote-a"]),
            currentModelID: "stale-model"
        )
        #expect(remotePreferred == "remote-a")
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

private final class InMemoryCredentialStore: ProviderCredentialStore, @unchecked Sendable {
    private var tokens: [String: String]

    init(tokens: [String: String] = [:]) {
        self.tokens = tokens
    }

    func authToken(for providerID: String) -> String? {
        tokens[providerID]
    }

    func setAuthToken(_ token: String?, for providerID: String) {
        if let token, !token.isEmpty {
            tokens[providerID] = token
        } else {
            tokens.removeValue(forKey: providerID)
        }
    }
}
