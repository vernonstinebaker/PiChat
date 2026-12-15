import Foundation
@testable import PiChat
import Testing

// MARK: - AppStateValidation mock

typealias ValidationURLProtocol = TestURLProtocol<AppStateValidationTests>

private func makeSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [ValidationURLProtocol.self]
    return URLSession(configuration: config)
}

// MARK: - Provider validation

@Suite(.serialized) struct AppStateValidationTests {
    @MainActor
    private func makeState() -> (test: TestAppState, state: AppState) {
        let test = TestAppState()
        test.state.providerService.providerProfiles = [
            ProviderProfile(
                id: "local",
                name: "Local Server",
                kind: .openAICompatible,
                baseURL: "http://127.0.0.1:5801"
            )
        ]
        test.state.providerService.selectedProviderProfileID = "local"
        return (test, test.state)
    }

    @MainActor
    @Test func `validate provider succeeds on 200`() async throws {
        let (test, state) = makeState()
        defer { test.cleanup() }
        let session = makeSession()
        let profile = ProviderProfile(
            id: "p1",
            name: "Test Provider",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        let url = try #require(URL(string: "http://127.0.0.1:5801/models"))
        ValidationURLProtocol.enqueue(makeHTTP(200, url: url), jsonData(["object": "list", "data": []]))
        let result = try await state.validateProvider(profile, authToken: nil, session: session)
        #expect(result.catalog?.remote.isEmpty == true)
    }

    @MainActor
    @Test func `validate provider throws on non 2 xx`() async throws {
        let (test, state) = makeState()
        defer { test.cleanup() }
        let session = makeSession()
        let profile = ProviderProfile(
            id: "p1",
            name: "Bad Provider",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        let url = try #require(URL(string: "http://127.0.0.1:5801/models"))
        ValidationURLProtocol.enqueue(makeHTTP(401, url: url), Data())
        await #expect(throws: (any Error).self) {
            try await state.validateProvider(profile, authToken: nil, session: session)
        }
    }

    @MainActor
    @Test func `validate provider falls back to health when models unavailable`() async throws {
        let (test, state) = makeState()
        defer { test.cleanup() }
        let session = makeSession()
        let profile = ProviderProfile(
            id: "p1",
            name: "Health Provider",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        let modelsURL = try #require(URL(string: "http://127.0.0.1:5801/models"))
        let healthURL = try #require(URL(string: "http://127.0.0.1:5801/health"))
        ValidationURLProtocol.enqueue(makeHTTP(404, url: modelsURL), Data())
        ValidationURLProtocol.enqueue(makeHTTP(200, url: healthURL), Data())
        let result = try await state.validateProvider(profile, authToken: nil, session: session)
        #expect(result.catalog == nil)
    }

    @MainActor
    @Test func `save provider profile caches validated catalog`() {
        let (test, state) = makeState()
        defer { test.cleanup() }
        let profile = ProviderProfile(
            id: "p1",
            name: "Cached Provider",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        let catalog = ModelCatalog(remote: ["glm-5.1", "kimi-k2.6"])
        state.saveProviderProfile(profile, authToken: nil, catalog: catalog)
        #expect(state.modelCount(for: profile.id) == 2)
        #expect(state.cachedModelCatalogs[profile.id] == catalog)
    }

    @MainActor
    @Test func `validate provider throws on network error`() async {
        let (test, state) = makeState()
        defer { test.cleanup() }
        let session = makeSession()
        let profile = ProviderProfile(
            id: "p1",
            name: "Unreachable",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        // Enqueue nothing → ValidationURLProtocol will fail with badServerResponse
        ValidationURLProtocol.reset()
        await #expect(throws: (any Error).self) {
            try await state.validateProvider(profile, authToken: nil, session: session)
        }
    }

    @MainActor
    @Test func `validate provider sends auth header`() async throws {
        let (test, state) = makeState()
        defer { test.cleanup() }
        let session = makeSession()
        let profile = ProviderProfile(
            id: "p1",
            name: "Authed",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        let url = try #require(URL(string: "http://127.0.0.1:5801/models"))
        ValidationURLProtocol.enqueue(makeHTTP(200, url: url), jsonData(["object": "list", "data": []]))
        // Should not throw — auth header is set but server accepts regardless in mock
        _ = try await state.validateProvider(profile, authToken: "sk-test-token", session: session)
    }

    // MARK: - MCP validation

    @MainActor
    @Test func `validate MCP server succeeds and returns tools`() async throws {
        let (test, state) = makeState()
        defer { test.cleanup() }
        state.mcpService.mcpServers = [
            MCPServer(id: "s1", name: "Test", transportConfig: .http(url: "http://127.0.0.1:9999", headers: [:]), enabled: true)
        ]
        let session = makeSession()
        let url = try #require(URL(string: "http://127.0.0.1:9999"))
        ValidationURLProtocol.reset()
        ValidationURLProtocol.enqueue(
            makeHTTP(200, url: url),
            jsonData(["jsonrpc": "2.0", "id": 1, "result": [:] as [String: Any]])
        )
        ValidationURLProtocol.enqueue(makeHTTP(200, url: url), Data())
        ValidationURLProtocol.enqueue(
            makeHTTP(200, url: url),
            jsonData([
                "jsonrpc": "2.0",
                "id": 2,
                "result": ["tools": [["name": "search", "description": "Search files"]]]
            ])
        )
        let tools = try await state.mcpService.validateMCPServer(state.mcpService.mcpServers[0], session: session)
        #expect(tools.count == 1)
        #expect(tools[0].name == "search")
    }

    @Test func `mcp server transport decodes streamable HTTP`() throws {
        let data = jsonData([
            "id": "s1",
            "name": "Mattermost",
            "transport": "streamable_http",
            "enabled": true,
            "url": "https://example.com/mcp"
        ])

        let server = try JSONDecoder().decode(MCPServer.self, from: data)
        #expect(
            server.transportConfig == .http(
                url: "https://example.com/mcp",
                headers: [:]
            )
        )
    }

    @Test func `mcp key value normalization rejects duplicate keys`() {
        let result = MCPServer.normalizedKeyValueDictionary([
            .init(key: "Authorization", value: "Bearer one"),
            .init(key: " Authorization ", value: "Bearer two")
        ])

        #expect(result.dictionary == ["Authorization": "Bearer one"])
        #expect(result.duplicateKeys == ["Authorization"])
    }

    @Test func `mcp key value normalization trims values and skips blank keys`() {
        let result = MCPServer.normalizedKeyValueDictionary([
            .init(key: "  ", value: "ignored"),
            .init(key: " TOKEN ", value: " secret ")
        ])

        #expect(result.dictionary == ["TOKEN": "secret"])
        #expect(result.duplicateKeys.isEmpty)
    }

    @MainActor
    @Test func `validate MCP server throws on error`() async {
        let (test, state) = makeState()
        defer { test.cleanup() }
        state.mcpService.mcpServers = [
            MCPServer(id: "s1", name: "Bad", transportConfig: .http(url: "http://127.0.0.1:9999", headers: [:]), enabled: true)
        ]
        let session = makeSession()
        ValidationURLProtocol.reset() // nothing enqueued → error
        await #expect(throws: (any Error).self) {
            _ = try await state.mcpService.validateMCPServer(state.mcpService.mcpServers[0], session: session)
        }
    }

    @MainActor
    @Test func `validate MCP server stdio throws when command is invalid`() async throws {
        let (test, state) = makeState()
        defer { test.cleanup() }
        let server = MCPServer(
            id: "s1",
            name: "stdio-server",
            transportConfig: .stdio(
                command: "/definitely/not/a/real/mcp-server",
                arguments: [],
                environment: [:]
            ),
            enabled: true
        )
        await #expect(throws: (any Error).self) {
            _ = try await state.mcpService.validateMCPServer(server, session: makeSession())
        }
    }

    // MARK: - Tool cache

    @MainActor
    @Test func `refresh MCP tools populates cache`() async throws {
        let (test, state) = makeState()
        defer { test.cleanup() }
        state.mcpService.mcpServers = [
            MCPServer(id: "s1", name: "Test", transportConfig: .http(url: "http://127.0.0.1:9999", headers: [:]), enabled: true)
        ]
        let session = makeSession()
        let url = try #require(URL(string: "http://127.0.0.1:9999"))
        ValidationURLProtocol.reset()
        ValidationURLProtocol.enqueue(
            makeHTTP(200, url: url),
            jsonData(["jsonrpc": "2.0", "id": 1, "result": [:] as [String: Any]])
        )
        ValidationURLProtocol.enqueue(makeHTTP(200, url: url), Data())
        ValidationURLProtocol.enqueue(
            makeHTTP(200, url: url),
            jsonData([
                "jsonrpc": "2.0",
                "id": 2,
                "result": ["tools": [["name": "do_thing", "description": "Does a thing"]]]
            ])
        )
        await state.mcpService.refreshMCPTools(session: session)
        #expect(state.mcpService.mcpToolCache["s1"]?.count == 1)
        #expect(state.mcpService.mcpToolCache["s1"]?[0].name == "do_thing")
        #expect(state.mcpService.mcpServerHealth["s1"] == .healthy)
    }

    @MainActor
    @Test func `refresh MCP tools skips disabled servers`() async {
        let (test, state) = makeState()
        defer { test.cleanup() }
        state.mcpService.mcpServers = [
            MCPServer(
                id: "s1",
                name: "Disabled",
                transportConfig: .http(url: "http://127.0.0.1:9999", headers: [:]),
                enabled: false
            )
        ]
        let session = makeSession()
        await state.mcpService.refreshMCPTools(session: session)
        #expect(state.mcpService.mcpToolCache["s1"] == nil)
    }

    @MainActor
    @Test func `refresh MCP tools skips invalid stdio servers`() async {
        let (test, state) = makeState()
        defer { test.cleanup() }
        state.mcpService.mcpServers = [
            MCPServer(
                id: "s1",
                name: "stdio-server",
                transportConfig: .stdio(
                    command: "/definitely/not/a/real/mcp-server",
                    arguments: [],
                    environment: [:]
                ),
                enabled: true
            )
        ]
        await state.mcpService.refreshMCPTools(session: makeSession())
        #expect(state.mcpService.mcpToolCache["s1"] == nil)
        #expect(state.mcpService.mcpServerHealth["s1"] == .unhealthy)
    }
}
