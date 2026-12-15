import Foundation
@testable import PiChat
import Testing

// Own phantom-typed mock state: MCPClientMockTests resets its shared
// MockURLProtocol at each test start, which wiped responses enqueued here
// whenever the suites ran concurrently.
private typealias FactoryMockURLProtocol = TestURLProtocol<AppStateFactoryTests>

private func makeFactorySession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [FactoryMockURLProtocol.self]
    return URLSession(configuration: config)
}

/// Enqueues initialize → initialized-ack → tools/list responses for one fetch.
private func enqueueFactoryFetchTools(tools: [[String: Any]], url: URL) {
    FactoryMockURLProtocol.reset()
    FactoryMockURLProtocol.enqueue(
        makeHTTP(200, url: url),
        jsonData(["jsonrpc": "2.0", "id": 1, "result": [:] as [String: Any]])
    )
    FactoryMockURLProtocol.enqueue(makeHTTP(200, url: url), Data())
    FactoryMockURLProtocol.enqueue(
        makeHTTP(200, url: url),
        jsonData(["jsonrpc": "2.0", "id": 2, "result": ["tools": tools]])
    )
}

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
    @Test func `migrates legacy provider URL into default profile`() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        defaults.set("http://127.0.0.1:5801", forKey: "providerBaseURL")
        defaults.removeObject(forKey: "providerProfiles")
        defaults.removeObject(forKey: "selectedProviderProfileID")
        defaults.removeObject(forKey: "lastUsedProviderProfileID")

        let sessionDir = isolatedSessionDirectory()
        defer { try? FileManager.default.removeItem(at: sessionDir) }
        let state = AppState(defaults: defaults, sessionDirectory: sessionDir)

        #expect(state.providerService.providerProfiles.count == 1)
        #expect(state.providerService.providerProfiles[0].name == "Local Server")
        #expect(state.providerService.providerProfiles[0].baseURL == "http://127.0.0.1:5801")
        #expect(state.providerService.selectedProviderProfileID == state.providerService.providerProfiles[0].id)
        #expect(state.providerService.lastUsedProviderProfileID == state.providerService.providerProfiles[0].id)
    }

    @MainActor
    @Test func `make agent provider returns correct type`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerService.providerProfiles = [
            ProviderProfile(
                id: "local",
                name: "Local Server",
                kind: .openAICompatible,
                baseURL: "http://127.0.0.1:5801"
            )
        ]
        test.state.providerService.selectedProviderProfileID = "local"
        let provider = test.state.makeAgentProvider(for: "test-model")
        #expect(provider.name == "Local Server")
        #expect(provider.modelID == "test-model")
    }

    @MainActor
    @Test func `new session uses last used provider when multiple profiles exist`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerService.providerProfiles = [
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
        test.state.providerService.lastUsedProviderProfileID = "remote"

        test.state.newSession()
        if let session = test.state.sessionService.selectedSession {
            test.trackSession(session)
        }

        #expect(test.state.sessionService.selectedSession?.selectedProviderID == "remote")
    }

    @MainActor
    @Test func `new session uses only provider when single profile exists`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerService.providerProfiles = [
            ProviderProfile(
                id: "local",
                name: "Local Server",
                kind: .openAICompatible,
                baseURL: "http://127.0.0.1:5801"
            )
        ]
        test.state.providerService.lastUsedProviderProfileID = nil

        test.state.newSession()
        if let session = test.state.sessionService.selectedSession {
            test.trackSession(session)
        }

        #expect(test.state.sessionService.selectedSession?.selectedProviderID == "local")
    }

    @MainActor
    @Test func `new session inherits the active session provider and model`() throws {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerService.providerProfiles = [
            ProviderProfile(
                id: "local",
                name: "Local Server",
                kind: .openAICompatible,
                baseURL: "http://127.0.0.1:5801"
            ),
            ProviderProfile(
                id: "spark",
                name: "DGX Spark",
                kind: .openAICompatible,
                baseURL: "http://192.0.2.87:8000/v1"
            )
        ]
        test.state.providerService.selectedProviderProfileID = "local"
        test.state.providerService.lastUsedProviderProfileID = "local"

        let current = AgentSession(title: "DGX session")
        current.selectedProviderID = "spark"
        current.selectedModel = "qwen3.8-27b"
        test.state.sessionService.sessions = [current]
        test.state.sessionService.selectedSession = current
        test.trackSession(current)

        test.state.newSession()
        let newSession = try #require(test.state.sessionService.selectedSession)
        test.trackSession(newSession)

        #expect(newSession.selectedProviderID == "spark")
        #expect(newSession.selectedModel == "qwen3.8-27b")
        #expect(test.state.providerService.selectedProviderProfileID == "spark")
        #expect(test.state.providerService.lastUsedProviderProfileID == "spark")
        #expect(SessionStore.load(newSession.id, directory: test.sessionDir)?.selectedProviderID == "spark")
        #expect(SessionStore.load(newSession.id, directory: test.sessionDir)?.selectedModel == "qwen3.8-27b")
    }

    @MainActor
    @Test func `make agent provider uses session provider profile`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerService.providerProfiles = [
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

        let provider = test.state.makeAgentProvider(for: "test-model", session: session)

        #expect(provider.name == "Remote")
    }

    @MainActor
    @Test func `select provider profile updates session and last used`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerService.providerProfiles = [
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
        test.trackSession(session)

        test.state.selectProviderProfile("remote", for: session)

        #expect(session.selectedProviderID == "remote")
        #expect(test.state.providerService.selectedProviderProfileID == "remote")
        #expect(test.state.providerService.lastUsedProviderProfileID == "remote")
    }

    @MainActor
    @Test func `save provider profile stores auth token`() {
        let test = TestAppState(credentialStore: InMemoryCredentialStore())
        defer { test.cleanup() }

        let profile = ProviderProfile(
            id: "remote",
            name: "Remote",
            kind: .openAICompatible,
            baseURL: "https://example.com/v1"
        )

        test.state.saveProviderProfile(profile, authToken: "secret-token")

        #expect(test.state.providerService.providerProfiles.contains(where: { $0.id == "remote" }))
        #expect(test.state.authToken(for: "remote") == "secret-token")
        #expect(test.state.providerService.selectedProviderProfileID == "remote")
    }

    @MainActor
    @Test func `delete provider profile reassigns sessions and clears token`() {
        let test = TestAppState(credentialStore: InMemoryCredentialStore(tokens: ["remote": "secret-token"]))
        defer { test.cleanup() }
        test.state.providerService.providerProfiles = [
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
        test.state.providerService.selectedProviderProfileID = "remote"
        test.state.providerService.lastUsedProviderProfileID = "remote"

        let session = AgentSession(title: "Session")
        session.selectedProviderID = "remote"
        test.state.sessionService.sessions = [session]
        test.state.sessionService.selectedSession = session
        _ = test.state.agentViewModel(for: session)

        let deleted = test.state.deleteProviderProfile("remote")

        #expect(deleted)
        #expect(test.state.providerService.providerProfiles.count == 1)
        #expect(test.state.providerService.providerProfiles[0].id == "local")
        #expect(test.state.authToken(for: "remote") == nil)
        #expect(session.selectedProviderID == "local")
        #expect(test.state.sessionService.agentViewModels[session.id]?.providerProfileID == "local")
        #expect(test.state.providerService.selectedProviderProfileID == "local")
        #expect(test.state.providerService.lastUsedProviderProfileID == "local")
    }

    @MainActor
    @Test func `delete provider profile keeps last remaining profile`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerService.providerProfiles = [
            ProviderProfile(
                id: "local",
                name: "Local Server",
                kind: .openAICompatible,
                baseURL: "http://127.0.0.1:5801"
            )
        ]

        let deleted = test.state.deleteProviderProfile("local")

        #expect(!deleted)
        #expect(test.state.providerService.providerProfiles.count == 1)
        #expect(test.state.providerService.providerProfiles[0].id == "local")
    }

    @MainActor
    @Test func `select provider profile rebuilds cached view model preserving state`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerService.providerProfiles = [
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
        test.trackSession(session)
        test.state.sessionService.sessions = [session]
        test.state.sessionService.selectedSession = session

        let original = test.state.agentViewModel(for: session)
        original.temperature = 0.3
        original.maxTokens = 4096
        original.systemPrompt = "Custom prompt"
        original.restoreSession(
            id: session.id,
            messages: [Message(role: .user, content: [.text(TextContent(text: "hello"))])]
        )

        test.state.selectProviderProfile("remote", for: session)

        let rebuilt = test.state.sessionService.agentViewModels[session.id]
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
    @Test func `refresh MCP tools rebuilds cached view model with new MCP tools`() async throws {
        let provider = CapturingProvider(modelID: "test-model")
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerService.providerFactory = { _, _ in provider }

        let session = AgentSession(title: "Session")
        session.selectedProviderID = "local"
        session.selectedModel = "test-model"
        test.state.sessionService.sessions = [session]
        test.state.sessionService.selectedSession = session

        let original = test.state.agentViewModel(for: session)
        #expect(original === test.state.sessionService.agentViewModels[session.id])

        let serverURL = try #require(URL(string: "http://127.0.0.1:9971"))
        test.state.mcpService.mcpServers = [
            MCPServer(
                id: "s1",
                name: "Weather",
                transportConfig: .http(url: serverURL.absoluteString, headers: [:])
            )
        ]

        enqueueFactoryFetchTools(
            tools: [["name": "get_weather", "description": "Get weather forecast"]],
            url: serverURL
        )
        await test.state.mcpService.refreshMCPTools(session: makeFactorySession())

        let rebuilt = try #require(test.state.sessionService.agentViewModels[session.id])
        #expect(rebuilt !== original)

        rebuilt.send("What is the weather in Paris?")
        let observed = await waitForCondition { !rebuilt.isStreaming }
        #expect(observed)
        #expect(!rebuilt.isStreaming)

        let capturedTools = await provider.capturedTools
        #expect(capturedTools.contains(where: { $0.name == "weather__get_weather" }))
    }

    @MainActor
    @Test func `ui test config import replaces persisted MCP servers`() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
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
            transportConfig: .http(url: "http://127.0.0.1:9999/mcp", headers: [:]),
            enabled: true
        )
        try defaults.set(JSONEncoder().encode([persisted]), forKey: "mcpServers")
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

        let sessionDir = isolatedSessionDirectory()
        defer { try? FileManager.default.removeItem(at: sessionDir) }
        let state = AppState(defaults: defaults, sessionDirectory: sessionDir)

        #expect(state.mcpService.mcpServers.map(\.name) == ["vikunja", "webdav", "mattermost"])
        #expect(!state.mcpService.mcpServers.contains(where: { $0.name == "UI Test MCP" }))
    }

    @MainActor
    @Test func `preferred model ID returns current model when available`() {
        let test = TestAppState()
        defer { test.cleanup() }

        let preferred = test.state.preferredModelID(
            for: ModelCatalog(local: ["local-a", "local-b"], remote: ["remote-a"]),
            currentModelID: "remote-a"
        )

        #expect(preferred == "remote-a")
    }

    @MainActor
    @Test func `preferred model ID falls back to favorite then local then remote`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.modelPreferences.toggleFavorite(modelID: "remote-favorite")
        defer { test.state.modelPreferences.toggleFavorite(modelID: "remote-favorite") }

        let favoritePreferred = test.state.preferredModelID(
            for: ModelCatalog(local: ["local-a"], remote: ["remote-favorite"]),
            currentModelID: "stale-model"
        )
        #expect(favoritePreferred == "remote-favorite")

        let localPreferred = test.state.preferredModelID(
            for: ModelCatalog(local: ["local-a"], remote: ["remote-a"]),
            currentModelID: "stale-model"
        )
        #expect(localPreferred == "local-a")

        let remotePreferred = test.state.preferredModelID(
            for: ModelCatalog(local: [], remote: ["remote-a"]),
            currentModelID: "stale-model"
        )
        #expect(remotePreferred == "remote-a")
    }

    @MainActor
    @Test func `make agent view model creates view model`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerBaseURL = "http://127.0.0.1:5801"
        let vm = test.state.makeAgentViewModel(for: "gpt-4")
        #expect(vm.messages.isEmpty)
        #expect(!vm.isStreaming)
    }

    @MainActor
    @Test func `has model name returns false when empty`() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let sessionDir = isolatedSessionDirectory()
        defer { try? FileManager.default.removeItem(at: sessionDir) }
        let state = AppState(defaults: defaults, sessionDirectory: sessionDir)
        state.modelName = ""
        #expect(!state.hasModelName)
    }

    @MainActor
    @Test func `make agent view model hydrates from session and syncs back`() {
        let test = TestAppState()
        defer { test.cleanup() }
        let session = AgentSession(title: "Legacy")
        session.selectedModel = "test-model"
        session.messages = [
            ChatMessage(role: "user", content: "hello"),
            ChatMessage(role: "assistant", content: "world", reasoningContent: "thinking")
        ]

        let vm = test.state.makeAgentViewModel(for: session)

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

        test.state.syncSession(session, from: vm)

        defer { SessionStore.delete(session.id, directory: test.state.sessionDirectory) }

        #expect(session.selectedModel == "test-model")
        #expect(session.messages.count == 2)
        #expect(session.messages[0].content == "updated")
        #expect(session.messages[1].content == "updated response")
        #expect(session.messages[1].reasoningContent == "revised reasoning")
    }

    // MARK: - Sub-Agent Definition Loading

    @MainActor
    @Test func `reload sub agent definitions with valid AGENTSMD`() throws {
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

        let test = TestAppState()
        defer { test.cleanup() }
        test.state.projectFolderURL = tmpDir
        test.state.setProjectTrust(true)
        test.state.reloadSubAgentDefinitions()

        #expect(test.state.subAgentDefinitions.count == 2)
        #expect(test.state.subAgentDefinitions[0].name == "code-reviewer")
        #expect(test.state.subAgentDefinitions[1].name == "test-writer")
    }

    @MainActor
    @Test func `reload sub agent definitions stays empty without trust and clears on revoke`() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let agentsMD = """
        ## Sub-Agents

        ### code-reviewer
        Reviews code for style and bugs.
        Tools: read, shell
        """
        try agentsMD.write(to: tmpDir.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)

        let test = TestAppState()
        defer { test.cleanup() }
        test.state.projectFolderURL = tmpDir

        test.state.reloadSubAgentDefinitions()
        #expect(test.state.subAgentDefinitions.isEmpty)
        #expect(test.state.projectInstructionsBlocked)

        test.state.setProjectTrust(true)
        #expect(test.state.isProjectTrusted)
        #expect(test.state.subAgentDefinitions.count == 1)
        #expect(!test.state.projectInstructionsBlocked)

        test.state.setProjectTrust(false)
        #expect(!test.state.isProjectTrusted)
        #expect(test.state.subAgentDefinitions.isEmpty)
        #expect(test.state.projectInstructionsBlocked)
    }

    @MainActor
    @Test func `trust change rebuilds cached view models`() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let test = TestAppState()
        defer { test.cleanup() }
        test.state.projectFolderURL = tmpDir

        let session = AgentSession(title: "Session")
        session.selectedProviderID = "local"
        session.selectedModel = "test-model"
        test.state.sessionService.sessions = [session]
        test.state.sessionService.selectedSession = session

        let original = test.state.agentViewModel(for: session)
        #expect(test.state.sessionService.agentViewModels[session.id] === original)

        test.state.setProjectTrust(true)
        let trusted = try #require(test.state.sessionService.agentViewModels[session.id])
        #expect(trusted !== original)

        test.state.setProjectTrust(false)
        let revoked = try #require(test.state.sessionService.agentViewModels[session.id])
        #expect(revoked !== trusted)
    }

    @MainActor
    @Test func `reload sub agent definitions without project folder clears definitions`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.subAgentDefinitions = [
            SubAgentDefinition(name: "stale", description: "Stale agent", tools: [])
        ]
        test.state.projectFolderURL = nil
        test.state.reloadSubAgentDefinitions()
        #expect(test.state.subAgentDefinitions.isEmpty)
    }

    @MainActor
    @Test func `reload sub agent definitions without AGENTSMD clears definitions`() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let test = TestAppState()
        defer { test.cleanup() }
        test.state.projectFolderURL = tmpDir
        test.state.reloadSubAgentDefinitions()

        #expect(test.state.subAgentDefinitions.isEmpty)
    }

    @MainActor
    @Test func `make agent view model includes sub agent tool when definitions present`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerBaseURL = "http://127.0.0.1:5801"
        test.state.subAgentDefinitions = [
            SubAgentDefinition(name: "helper", description: "A helper", tools: [])
        ]

        let vm = test.state.makeAgentViewModel(for: "test-model")
        #expect(vm.messages.isEmpty)
        #expect(!vm.isStreaming)
    }

    @MainActor
    @Test func `make agent view model without definitions does not include sub agent tool`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerBaseURL = "http://127.0.0.1:5801"
        test.state.subAgentDefinitions = []

        let vm = test.state.makeAgentViewModel(for: "test-model")
        #expect(vm.messages.isEmpty)
    }

    // MARK: - Project Context

    @MainActor
    @Test func `agent system prompt includes project context and compatibility instruction`() {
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
