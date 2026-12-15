import Foundation
import PiChat
import Testing

struct RealMCPIntegrationTests {
    private var realMCPTestsEnabled: Bool {
        ProcessInfo.processInfo.environment["PICHAT_ENABLE_REAL_MCP_TESTS"] == "1"
    }

    @Test
    func `real llmserverplus MCP config refreshes vikunja, webdav, and mattermost`() async throws {
        guard realMCPTestsEnabled else {
            return
        }

        try await withLiveServerLock {
            let servers = try loadReferenceServers(names: ["vikunja", "webdav", "mattermost"])
            let snapshot = await refreshSnapshot(for: servers)

            if let referenceHealth = await loadReferenceHealthIfAvailable(names: ["vikunja", "webdav", "mattermost"]) {
                for server in servers {
                    let expectedConnected = referenceHealth[server.name]?.connected == true
                    let expectedHealth: MCPServerHealthState = expectedConnected ? .healthy : .unhealthy
                    #expect(
                        snapshot.health[server.id] == expectedHealth,
                        "Expected \(server.name) to match reference health"
                    )
                    let tools = snapshot.toolCache[server.id] ?? []
                    #expect(
                        tools.count == (referenceHealth[server.name]?.toolCount ?? 0),
                        "Expected \(server.name) tool count to match reference"
                    )
                }

                #expect(snapshot.activeToolNames.contains { $0.hasPrefix("vikunja__") })
                #expect(snapshot.activeToolNames.contains { $0.hasPrefix("webdav__") })
                #expect(!snapshot.activeToolNames.contains { $0.hasPrefix("mattermost__") })
            } else {
                assertDirectPiChatSnapshot(snapshot, servers: servers)
            }
        }
    }

    private func loadReferenceServers(names: Set<String>) throws -> [MCPServer] {
        let path = NSString(string: "~/.llmserverplus/config.json").expandingTildeInPath
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let config = try JSONDecoder().decode(LLMServerPlusConfig.self, from: data)
        let servers = config.mcpServers.filter { names.contains($0.name) }.map(\.asPiChatServer)

        guard servers.count == names.count else {
            throw RealMCPIntegrationError.missingServer
        }

        return servers
    }

    private func loadReferenceHealthIfAvailable(names: Set<String>) async -> [String: MCPServerReferenceHealth]? {
        var result: [String: MCPServerReferenceHealth] = [:]
        for name in names {
            guard let url = URL(string: "http://127.0.0.1:5801/mcp/servers/\(name)/health") else {
                return nil
            }

            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    return nil
                }
                result[name] = try JSONDecoder().decode(MCPServerReferenceHealth.self, from: data)
            } catch {
                return nil
            }
        }
        return result
    }

    private func assertDirectPiChatSnapshot(_ snapshot: MCPRefreshSnapshot, servers: [MCPServer]) {
        let serverByName = Dictionary(uniqueKeysWithValues: servers.map { ($0.name, $0) })

        guard
            let vikunja = serverByName["vikunja"],
            let webdav = serverByName["webdav"],
            let mattermost = serverByName["mattermost"] else
        {
            Issue.record("Missing expected MCP servers in direct PiChat snapshot assertions")
            return
        }

        #expect(snapshot.health[vikunja.id] == .healthy)
        #expect((snapshot.toolCache[vikunja.id] ?? []).isEmpty == false)
        #expect(snapshot.activeToolNames.contains { $0.hasPrefix("vikunja__") })

        #expect(snapshot.health[webdav.id] == .healthy)
        #expect((snapshot.toolCache[webdav.id] ?? []).isEmpty == false)
        #expect(snapshot.activeToolNames.contains { $0.hasPrefix("webdav__") })

        let mattermostHealth = snapshot.health[mattermost.id]
        #expect(mattermostHealth != .unknown)
        if mattermostHealth == .healthy {
            #expect((snapshot.toolCache[mattermost.id] ?? []).isEmpty == false)
            #expect(snapshot.activeToolNames.contains { $0.hasPrefix("mattermost__") })
        } else {
            #expect((snapshot.toolCache[mattermost.id] ?? []).isEmpty)
            #expect(!snapshot.activeToolNames.contains { $0.hasPrefix("mattermost__") })
        }
    }

    @MainActor
    private func refreshSnapshot(for servers: [MCPServer]) async -> MCPRefreshSnapshot {
        let previousMode = ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MODE"]
        setenv("PICHAT_UI_TEST_MODE", "1", 1)
        defer {
            if let previousMode {
                setenv("PICHAT_UI_TEST_MODE", previousMode, 1)
            } else {
                unsetenv("PICHAT_UI_TEST_MODE")
            }
        }

        let defaults = UserDefaults(suiteName: "pichat-integration-test-\(UUID().uuidString)")!
        let sessionDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pichat-integration-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: sessionDir) }
        let state = AppState(defaults: defaults, sessionDirectory: sessionDir)
        state.mcpService.mcpServers = servers
        state.mcpService.mcpToolCache = [:]
        state.mcpService.mcpActiveTools = []
        state.mcpService.mcpServerHealth = [:]
        await state.mcpService.refreshMCPTools()
        return MCPRefreshSnapshot(
            health: state.mcpService.mcpServerHealth,
            toolCache: state.mcpService.mcpToolCache,
            activeToolNames: state.mcpService.mcpActiveTools.map(\.definition.name)
        )
    }
}

private struct MCPRefreshSnapshot {
    let health: [String: MCPServerHealthState]
    let toolCache: [String: [MCPToolInfo]]
    let activeToolNames: [String]
}

private struct MCPServerReferenceHealth: Decodable {
    let name: String
    let toolCount: Int
    let connected: Bool
}

private struct LLMServerPlusConfig: Decodable {
    let mcpServers: [LLMServerPlusMCPServer]

    private enum CodingKeys: String, CodingKey {
        case mcpServers = "mcp_servers"
    }
}

private struct LLMServerPlusMCPServer: Decodable {
    let id: String
    let name: String
    let transport: String
    let enabled: Bool
    let url: String?
    let headers: [String: String]
    let command: String?
    let arguments: [String]
    let environment: [String: String]
    let toolPrefix: String

    var asPiChatServer: MCPServer {
        let config: MCPTransportConfig = if transport == "stdio" {
            .stdio(
                command: command ?? "",
                arguments: arguments,
                environment: environment
            )
        } else {
            .http(url: url ?? "", headers: headers)
        }
        return MCPServer(
            id: id,
            name: name,
            transportConfig: config,
            enabled: enabled,
            toolPrefix: toolPrefix
        )
    }
}

private enum RealMCPIntegrationError: Error {
    case missingServer
}
