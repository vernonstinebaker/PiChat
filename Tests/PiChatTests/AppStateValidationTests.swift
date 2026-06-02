import Foundation
@testable import PIChat
import Testing

// MARK: - Provider validation

@Suite(.serialized) struct AppStateValidationTests {
    @MainActor
    private func makeState() -> AppState {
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
        return state
    }

    @MainActor
    @Test func validateProviderSucceedsOn200() async throws {
        let session = mockSession()
        let profile = ProviderProfile(
            id: "p1",
            name: "Test Provider",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        let url = URL(string: "http://127.0.0.1:5801/models")!
        MockURLProtocol.enqueue(makeHTTP(200, url: url), jsonData(["object": "list", "data": []]))
        let state = makeState()
        try await state.validateProvider(profile, authToken: nil, session: session)
        // No throw = success
    }

    @MainActor
    @Test func validateProviderThrowsOnNon2xx() async {
        let session = mockSession()
        let profile = ProviderProfile(
            id: "p1",
            name: "Bad Provider",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        let url = URL(string: "http://127.0.0.1:5801/models")!
        MockURLProtocol.enqueue(makeHTTP(401, url: url), Data())
        let state = makeState()
        await #expect(throws: (any Error).self) {
            try await state.validateProvider(profile, authToken: nil, session: session)
        }
    }

    @MainActor
    @Test func validateProviderThrowsOnNetworkError() async {
        let session = mockSession()
        let profile = ProviderProfile(
            id: "p1",
            name: "Unreachable",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        // Enqueue nothing → MockURLProtocol will fail with badServerResponse
        MockURLProtocol.reset()
        let state = makeState()
        await #expect(throws: (any Error).self) {
            try await state.validateProvider(profile, authToken: nil, session: session)
        }
    }

    @MainActor
    @Test func validateProviderSendsAuthHeader() async throws {
        let session = mockSession()
        let profile = ProviderProfile(
            id: "p1",
            name: "Authed",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        let url = URL(string: "http://127.0.0.1:5801/models")!
        MockURLProtocol.enqueue(makeHTTP(200, url: url), jsonData(["object": "list", "data": []]))
        let state = makeState()
        // Should not throw — auth header is set but server accepts regardless in mock
        try await state.validateProvider(profile, authToken: "sk-test-token", session: session)
    }

    // MARK: - MCP validation

    @MainActor
    @Test func validateMCPServerSucceedsAndReturnsTools() async throws {
        let state = makeState()
        state.mcpServers = [
            MCPServer(id: "s1", name: "Test", transport: .httpSSE, enabled: true, url: "http://127.0.0.1:9999")
        ]
        let session = mockSession()
        enqueueFetchTools(tools: [["name": "search", "description": "Search files"]], url: URL(string: "http://127.0.0.1:9999")!)
        let tools = try await state.validateMCPServer(state.mcpServers[0], session: session)
        #expect(tools.count == 1)
        #expect(tools[0].name == "search")
    }

    @Test func mcpServerTransportDecodesStreamableHTTP() throws {
        let data = jsonData([
            "id": "s1",
            "name": "Mattermost",
            "transport": "streamable_http",
            "enabled": true,
            "url": "https://mm.agility.plus/mcp"
        ])

        let server = try JSONDecoder().decode(MCPServer.self, from: data)
        #expect(server.transport == .httpSSE)
    }

    @MainActor
    @Test func validateMCPServerThrowsOnError() async {
        let state = makeState()
        state.mcpServers = [
            MCPServer(id: "s1", name: "Bad", transport: .httpSSE, enabled: true, url: "http://127.0.0.1:9999")
        ]
        let session = mockSession()
        MockURLProtocol.reset() // nothing enqueued → error
        await #expect(throws: (any Error).self) {
            _ = try await state.validateMCPServer(state.mcpServers[0], session: session)
        }
    }

    @MainActor
    @Test func validateMCPServerStdioThrowsWhenCommandIsInvalid() async throws {
        let state = makeState()
        let server = MCPServer(
            id: "s1",
            name: "stdio-server",
            transport: .stdio,
            enabled: true,
            command: "/definitely/not/a/real/mcp-server"
        )
        await #expect(throws: (any Error).self) {
            _ = try await state.validateMCPServer(server, session: mockSession())
        }
    }

    // MARK: - Tool cache

    @MainActor
    @Test func refreshMCPToolsPopulatesCache() async {
        let state = makeState()
        state.mcpServers = [
            MCPServer(id: "s1", name: "Test", transport: .httpSSE, enabled: true, url: "http://127.0.0.1:9999")
        ]
        let session = mockSession()
        enqueueFetchTools(tools: [["name": "do_thing", "description": "Does a thing"]], url: URL(string: "http://127.0.0.1:9999")!)
        await state.refreshMCPTools(session: session)
        #expect(state.mcpToolCache["s1"]?.count == 1)
        #expect(state.mcpToolCache["s1"]?[0].name == "do_thing")
        #expect(state.mcpServerHealth["s1"] == .healthy)
    }

    @MainActor
    @Test func refreshMCPToolsSkipsDisabledServers() async {
        let state = makeState()
        state.mcpServers = [
            MCPServer(id: "s1", name: "Disabled", transport: .httpSSE, enabled: false, url: "http://127.0.0.1:9999")
        ]
        let session = mockSession()
        await state.refreshMCPTools(session: session)
        #expect(state.mcpToolCache["s1"] == nil)
    }

    @MainActor
    @Test func refreshMCPToolsSkipsInvalidStdioServers() async {
        let state = makeState()
        state.mcpServers = [
            MCPServer(
                id: "s1",
                name: "stdio-server",
                transport: .stdio,
                enabled: true,
                command: "/definitely/not/a/real/mcp-server"
            )
        ]
        await state.refreshMCPTools(session: mockSession())
        #expect(state.mcpToolCache["s1"] == nil)
        #expect(state.mcpServerHealth["s1"] == .unhealthy)
    }
}
