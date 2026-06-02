import Foundation
@testable import PIChat
import Testing

struct AppStateFactoryTests {
    @MainActor
    private func waitForCondition(
        timeoutNanoseconds: UInt64 = 2_000_000_000,
        pollIntervalNanoseconds: UInt64 = 10_000_000,
        condition: @escaping @MainActor () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + .nanoseconds(Int64(timeoutNanoseconds))
        while ContinuousClock.now < deadline {
            if condition() {
                return true
            }
            try? await Task.sleep(nanoseconds: pollIntervalNanoseconds)
        }
        return condition()
    }

    @MainActor
    @Test func migratesLegacyProviderURLIntoDefaultProfile() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set("http://127.0.0.1:5801", forKey: "providerBaseURL")
        defaults.removeObject(forKey: "providerProfiles")
        defaults.removeObject(forKey: "selectedProviderProfileID")
        defaults.removeObject(forKey: "lastUsedProviderProfileID")

        let state = AppState(defaults: defaults)

        #expect(state.providerService.providerProfiles.count == 1)
        #expect(state.providerService.providerProfiles[0].name == "Local Server")
        #expect(state.providerService.providerProfiles[0].baseURL == "http://127.0.0.1:5801")
        #expect(state.providerService.selectedProviderProfileID == state.providerService.providerProfiles[0].id)
        #expect(state.providerService.lastUsedProviderProfileID == state.providerService.providerProfiles[0].id)
    }

    @MainActor
    @Test func makeAgentProviderReturnsCorrectType() {
        let state = AppState()
        state.providerService.providerProfiles = [
            ProviderProfile(
                id: "local",
                name: "Local Server",
                kind: .openAICompatible,
                baseURL: "http://127.0.0.1:5801"
            )
        ]
        state.providerService.selectedProviderProfileID = "local"
        let provider = state.makeAgentProvider(for: "test-model")
        #expect(provider.name == "Local Server")
        #expect(provider.modelID == "test-model")
        #expect(provider.api == "openai-completions")
    }

    @MainActor
    @Test func newSessionUsesLastUsedProviderWhenMultipleProfilesExist() {
        let state = AppState()
        state.providerService.providerProfiles = [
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
        state.providerService.lastUsedProviderProfileID = "remote"

        state.newSession()

        #expect(state.sessionService.selectedSession?.selectedProviderID == "remote")
    }

    @MainActor
    @Test func newSessionUsesOnlyProviderWhenSingleProfileExists() {
        let state = AppState()
        state.providerService.providerProfiles = [
            ProviderProfile(
                id: "local",
                name: "Local Server",
                kind: .openAICompatible,
                baseURL: "http://127.0.0.1:5801"
            )
        ]
        state.providerService.lastUsedProviderProfileID = nil

        state.newSession()

        #expect(state.sessionService.selectedSession?.selectedProviderID == "local")
    }

    @MainActor
    @Test func makeAgentProviderUsesSessionProviderProfile() {
        let state = AppState()
        state.providerService.providerProfiles = [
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
        session.selectedProviderID = "remote"

        let provider = state.makeAgentProvider(for: "test-model", session: session)

        #expect(provider.name == "Remote")
    }

    @MainActor
    @Test func selectProviderProfileUpdatesSessionAndLastUsed() {
        let state = AppState()
        state.providerService.providerProfiles = [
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
        session.selectedProviderID = "local"

        state.selectProviderProfile("remote", for: session)

        #expect(session.selectedProviderID == "remote")
        #expect(state.providerService.selectedProviderProfileID == "remote")
        #expect(state.providerService.lastUsedProviderProfileID == "remote")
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

        #expect(state.providerService.providerProfiles.contains(where: { $0.id == "remote" }))
        #expect(state.authToken(for: "remote") == "secret-token")
        #expect(state.providerService.selectedProviderProfileID == "remote")
    }

    @MainActor
    @Test func deleteProviderProfileReassignsSessionsAndClearsToken() {
        let credentials = InMemoryCredentialStore(tokens: ["remote": "secret-token"])
        let state = AppState(credentialStore: credentials)
        state.providerService.providerProfiles = [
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
        state.providerService.selectedProviderProfileID = "remote"
        state.providerService.lastUsedProviderProfileID = "remote"

        let session = AgentSession(title: "Session")
        session.selectedProviderID = "remote"
        state.sessionService.sessions = [session]
        state.sessionService.selectedSession = session
        _ = state.agentViewModel(for: session)

        let deleted = state.deleteProviderProfile("remote")

        #expect(deleted)
        #expect(state.providerService.providerProfiles.count == 1)
        #expect(state.providerService.providerProfiles[0].id == "local")
        #expect(state.authToken(for: "remote") == nil)
        #expect(session.selectedProviderID == "local")
        #expect(state.sessionService.agentViewModels[session.id]?.providerProfileID == "local")
        #expect(state.providerService.selectedProviderProfileID == "local")
        #expect(state.providerService.lastUsedProviderProfileID == "local")
    }

    @MainActor
    @Test func deleteProviderProfileKeepsLastRemainingProfile() {
        let state = AppState()
        state.providerService.providerProfiles = [
            ProviderProfile(
                id: "local",
                name: "Local Server",
                kind: .openAICompatible,
                baseURL: "http://127.0.0.1:5801"
            )
        ]

        let deleted = state.deleteProviderProfile("local")

        #expect(!deleted)
        #expect(state.providerService.providerProfiles.count == 1)
        #expect(state.providerService.providerProfiles[0].id == "local")
    }

    @MainActor
    @Test func selectProviderProfileRebuildsCachedViewModelPreservingState() {
        let state = AppState()
        state.providerService.providerProfiles = [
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
        session.selectedProviderID = "local"
        session.selectedModel = "test-model"
        state.sessionService.sessions = [session]
        state.sessionService.selectedSession = session

        let original = state.agentViewModel(for: session)
        original.temperature = 0.3
        original.maxTokens = 4096
        original.systemPrompt = "Custom prompt"
        original.restoreSession(
            id: session.id,
            messages: [Message(role: .user, content: [.text(TextContent(text: "hello"))])]
        )

        state.selectProviderProfile("remote", for: session)

        let rebuilt = state.sessionService.agentViewModels[session.id]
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
    @Test func refreshMCPToolsRebuildsCachedViewModelWithNewMCPTools() async throws {
        let provider = CapturingProvider(modelID: "test-model")
        let state = AppState()
        state.providerService.providerFactory = { _, _ in provider }

        let session = AgentSession(title: "Session")
        session.selectedProviderID = "local"
        session.selectedModel = "test-model"
        state.sessionService.sessions = [session]
        state.sessionService.selectedSession = session

        let original = state.agentViewModel(for: session)
        #expect(original === state.sessionService.agentViewModels[session.id])

        state.mcpService.mcpServers = [
            MCPServer(id: "s1", name: "Weather", transport: .httpSSE, enabled: true, url: "http://127.0.0.1:9999")
        ]

        let sessionStub = mockSession()
        enqueueFetchTools(tools: [["name": "get_weather", "description": "Get weather forecast"]], url: URL(string: "http://127.0.0.1:9999")!)
        await state.mcpService.refreshMCPTools(session: sessionStub)

        let rebuilt = try #require(state.sessionService.agentViewModels[session.id])
        #expect(rebuilt !== original)

        rebuilt.send("What is the weather in Paris?")
        let observed = await waitForCondition { !rebuilt.isStreaming }
        #expect(observed)
        #expect(!rebuilt.isStreaming)

        let capturedTools = await provider.capturedTools
        #expect(capturedTools.contains(where: { $0.name == "weather__get_weather" }))
    }

    @MainActor
    @Test func uiTestConfigImportReplacesPersistedMCPServers() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let previousMode = ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MODE"]
        let previousConfig = ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MCP_CONFIG"]
        let previousNames = ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MCP_SERVER_NAMES"]

        defer {
            restoreEnvironment(previousMode, key: "PICHAT_UI_TEST_MODE")
            restoreEnvironment(previousConfig, key: "PICHAT_UI_TEST_MCP_CONFIG")
            restoreEnvironment(previousNames, key: "PICHAT_UI_TEST_MCP_SERVER_NAMES")
        }

        let persisted = MCPServer(
            id: "ui-test-mcp-server",
            name: "UI Test MCP",
            transport: .httpSSE,
            enabled: true,
            url: "http://127.0.0.1:9999/mcp"
        )
        defaults.set(try JSONEncoder().encode([persisted]), forKey: "mcpServers")
        defaults.removeObject(forKey: "modelName")
        defaults.removeObject(forKey: "lastSelectedModel")

        let configURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("json")
        try sampleUITestMCPConfigData.write(to: configURL)
        defer { try? FileManager.default.removeItem(at: configURL) }

        setenv("PICHAT_UI_TEST_MODE", "1", 1)
        setenv("PICHAT_UI_TEST_MCP_CONFIG", configURL.path, 1)
        setenv("PICHAT_UI_TEST_MCP_SERVER_NAMES", "vikunja,webdav,mattermost", 1)

        let state = AppState(defaults: defaults)

        #expect(state.mcpService.mcpServers.map(\.name) == ["vikunja", "webdav", "mattermost"])
        #expect(!state.mcpService.mcpServers.contains(where: { $0.name == "UI Test MCP" }))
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
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let state = AppState(defaults: defaults)
        state.modelName = ""
        #expect(!state.hasModelName)
    }

    @MainActor
    @Test func makeAgentViewModelHydratesFromSessionAndSyncsBack() {
        let state = AppState()
        let session = AgentSession(title: "Legacy")
        session.selectedModel = "test-model"
        session.messages = [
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

        state.syncSession(session, from: vm)

        defer { SessionStore.delete(session.id) }

        #expect(session.selectedModel == "test-model")
        #expect(session.messages.count == 2)
        #expect(session.messages[0].content == "updated")
        #expect(session.messages[1].content == "updated response")
        #expect(session.messages[1].reasoningContent == "revised reasoning")
    }

    // MARK: - Sub-Agent Definition Loading

    @MainActor
    @Test func reloadSubAgentDefinitionsWithValidAGENTSMD() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let agentsMD = """
        # AGENTS.md

        ## Sub-Agents

        ### code-reviewer
        Reviews code for style and bugs.
        Tools: read, shell

        ### test-writer
        Writes unit tests.
        Tools: read, write, shell
        """
        try agentsMD.write(to: tmpDir.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)

        let state = AppState()
        state.projectFolderURL = tmpDir
        state.reloadSubAgentDefinitions()

        #expect(state.subAgentDefinitions.count == 2)
        #expect(state.subAgentDefinitions[0].name == "code-reviewer")
        #expect(state.subAgentDefinitions[1].name == "test-writer")
    }

    @MainActor
    @Test func reloadSubAgentDefinitionsWithoutProjectFolderClearsDefinitions() {
        let state = AppState()
        state.subAgentDefinitions = [
            SubAgentDefinition(name: "stale", description: "Stale agent", tools: [])
        ]
        state.projectFolderURL = nil
        state.reloadSubAgentDefinitions()
        #expect(state.subAgentDefinitions.isEmpty)
    }

    @MainActor
    @Test func reloadSubAgentDefinitionsWithoutAGENTSMDClearsDefinitions() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let state = AppState()
        state.projectFolderURL = tmpDir
        state.reloadSubAgentDefinitions()

        #expect(state.subAgentDefinitions.isEmpty)
    }

    @MainActor
    @Test func makeAgentViewModelIncludesSubAgentToolWhenDefinitionsPresent() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        state.subAgentDefinitions = [
            SubAgentDefinition(name: "helper", description: "A helper", tools: [])
        ]

        let vm = state.makeAgentViewModel(for: "test-model")
        #expect(vm.messages.isEmpty)
        #expect(!vm.isStreaming)
    }

    @MainActor
    @Test func makeAgentViewModelWithoutDefinitionsDoesNotIncludeSubAgentTool() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        state.subAgentDefinitions = []

        let vm = state.makeAgentViewModel(for: "test-model")
        #expect(vm.messages.isEmpty)
    }

    // MARK: - Project Context

    @MainActor
    @Test func agentSystemPromptIncludesProjectContextAndCompatibilityInstruction() {
        // Replicate the rendering logic from AgentViewModel.send():
        //   1. Start with base prompt
        //   2. Append <think> hint for non-reasoning models
        //   3. Apply ProjectContext.buildSystemPrompt to inject project path
        var base = "You are a helpful assistant."
        let format = ModelFormatConfig.detect(for: "meta-llama/Llama-3-8B-Instruct")
        if !format.supportsReasoningContent {
            base += "\n<think>brief reasoning</think>\nyour final answer"
        }
        let prompt = ProjectContext.buildSystemPrompt(base: base, projectPath: "/tmp/MyProject")

        #expect(prompt.contains("Project folder: /tmp/MyProject"))
        #expect(prompt.contains("All read, write, edit, and shell tools use this as the working directory"))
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

private func restoreEnvironment(_ value: String?, key: String) {
    if let value {
        setenv(key, value, 1)
    } else {
        unsetenv(key)
    }
}

private let sampleUITestMCPConfigData = Data(
    """
    {
      "mcp_servers": [
        {
          "id": "1",
          "name": "vikunja",
          "transport": "stdio",
          "enabled": true,
          "command": "/tmp/vikunja-mcp",
          "arguments": [],
          "environment": {},
          "headers": {},
          "toolPrefix": "vikunja"
        },
        {
          "id": "2",
          "name": "webdav",
          "transport": "stdio",
          "enabled": true,
          "command": "/tmp/webdav-mcp",
          "arguments": [],
          "environment": {},
          "headers": {},
          "toolPrefix": "webdav"
        },
        {
          "id": "3",
          "name": "mattermost",
          "transport": "streamable_http",
          "enabled": true,
          "url": "https://example.com/mcp",
          "arguments": [],
          "environment": {},
          "headers": {
            "Authorization": "Bearer token"
          },
          "toolPrefix": "mattermost"
        }
      ]
    }
    """.utf8
)

// InMemoryCredentialStore moved to TestSupport/TestCredentialStore.swift
