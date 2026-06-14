import Foundation
import Observation
import os.log

private let mcpServiceLog = Logger(subsystem: "plus.agility.PiChat", category: "MCPService")

@MainActor
@Observable
public final class MCPService {
    public var mcpServers: [MCPServer] = []
    public var mcpActiveTools: [any Tool] = []
    public var mcpToolCache: [String: [MCPToolInfo]] = [:]
    public var mcpServerHealth: [String: MCPServerHealthState] = [:]
    public var mcpToolRevision: Int = 0
    public var uiTestMCPDiagnostics: String = ""

    /// Called whenever `refreshMCPTools` finishes processing.
    /// AppState wires this to rebuild agent view models.
    public var onToolsChanged: (@MainActor () -> Void)?

    public init() {}

    /// Connects to every enabled MCP server, fetches its tool list, and stores the result.
    public func refreshMCPTools(session: URLSession = .shared) async {
        let serverCount = mcpServers.count
        let enabledCount = mcpServers.filter(\.enabled).count
        mcpServiceLog.debug("refreshMCPTools started: \(serverCount) servers, \(enabledCount) enabled")
        var tools: [any Tool] = []
        var cache: [String: [MCPToolInfo]] = [:]
        var health: [String: MCPServerHealthState] = [:]

        func publishPartialState() {
            mcpToolCache = cache
            mcpServerHealth = health
            publishUITestRefreshSummary(cache: cache, health: health)
        }

        for server in mcpServers where server.enabled {
            mcpServiceLog
                .debug("refreshMCPTools connecting to \(server.name) (\(String(describing: server.transport)))")
            do {
                guard let client = makeMCPClient(for: server, session: session) else {
                    mcpServiceLog.error("refreshMCPTools could not create client for \(server.name)")
                    health[server.id] = .unknown
                    publishPartialState()
                    continue
                }

                let infos = try await client.fetchTools()
                let prefix = resolvedToolPrefix(for: server)
                let serverTools = infos.map { MCPClientTool(info: $0, client: client, prefix: prefix) }
                tools += serverTools
                cache[server.id] = infos
                health[server.id] = .healthy
                mcpServiceLog
                    .debug(
                        "refreshMCPTools \(server.name): loaded \(infos.count) tools with prefix '\(prefix)': \(serverTools.map(\.definition.name).joined(separator: ", "))"
                    )
            } catch {
                mcpServiceLog.error("refreshMCPTools \(server.name) failed: \(error.localizedDescription)")
                health[server.id] = .unhealthy
            }

            publishPartialState()
        }

        for server in mcpServers where !server.enabled {
            health[server.id] = .unknown
        }

        mcpActiveTools = tools
        mcpToolCache = cache
        mcpServerHealth = health
        publishPartialState()
        mcpToolRevision += 1
        onToolsChanged?()
        let revision = mcpToolRevision
        mcpServiceLog.debug("refreshMCPTools finished: \(tools.count) active MCP tools, revision \(revision)")
    }

    /// Validates an MCP server by connecting and fetching its tool list.
    public func validateMCPServer(
        _ server: MCPServer,
        session: URLSession = .shared
    ) async throws -> [MCPToolInfo] {
        guard let client = makeMCPClient(for: server, session: session) else {
            throw MCPClientError.invalidResponse
        }
        return try await client.fetchTools()
    }

    public func makeMCPClient(for server: MCPServer, session: URLSession) -> MCPClient? {
        switch server.transport {
        case .httpSSE:
            guard let urlString = server.url, let url = URL(string: urlString) else { return nil }
            return MCPClient(url: url, headers: server.headers, session: session)
        case .stdio:
            guard let command = server.command, !command.isEmpty else { return nil }
            return MCPClient(
                command: command,
                arguments: server.arguments,
                environment: server.environment,
                session: session
            )
        }
    }

    public func saveMCPServer(_ server: MCPServer) {
        if let idx = mcpServers.firstIndex(where: { $0.id == server.id }) {
            mcpServers[idx] = server
        } else {
            mcpServers.append(server)
        }
        Task { await refreshMCPTools() }
    }

    public func deleteMCPServer(_ id: String) {
        mcpServers.removeAll { $0.id == id }
        Task { await refreshMCPTools() }
    }

    public func resolvedToolPrefix(for server: MCPServer) -> String {
        let trimmed = server.toolPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return MCPServer.sanitizedToolPrefix(trimmed)
        }
        return MCPServer.sanitizedToolPrefix(server.name)
    }
}

// MARK: - UI Test Support

extension MCPService {
    public func loadUITestMCPServers() -> [MCPServer]? {
        let environment = ProcessInfo.processInfo.environment
        let requestedNamesRaw = environment["PICHAT_UI_TEST_MCP_SERVER_NAMES"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        uiTestMCPDiagnostics += "|configEnv=\(environment["PICHAT_UI_TEST_MCP_CONFIG"] == nil ? "missing" : "present")"
        uiTestMCPDiagnostics += "|namesEnv=\(requestedNamesRaw.isEmpty ? "missing" : requestedNamesRaw)"

        guard
            let rawPath = environment["PICHAT_UI_TEST_MCP_CONFIG"]?
                .trimmingCharacters(in: .whitespacesAndNewlines),
            !rawPath.isEmpty else
        {
            uiTestMCPDiagnostics += "|result=no-config-path"
            print("[UI TEST MCP] no config path provided")
            return nil
        }

        let path = NSString(string: rawPath).expandingTildeInPath
        let url = URL(fileURLWithPath: path)
        uiTestMCPDiagnostics += "|path=\(path)"

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            uiTestMCPDiagnostics += "|result=read-failed"
            print("[UI TEST MCP] failed to read config at \(path): \(error.localizedDescription)")
            return nil
        }

        let config: UITestMCPConfig
        do {
            config = try JSONDecoder().decode(UITestMCPConfig.self, from: data)
        } catch {
            uiTestMCPDiagnostics += "|result=decode-failed"
            print("[UI TEST MCP] failed to decode config at \(path): \(error)")
            return nil
        }

        let requestedNames = Set(
            (environment["PICHAT_UI_TEST_MCP_SERVER_NAMES"] ?? "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )

        if requestedNames.isEmpty {
            let mapped = config.mcpServers.map(\.asMCPServer)
            uiTestMCPDiagnostics += "|result=loaded:\(mapped.map(\.name).joined(separator: ","))"
            print("[UI TEST MCP] loaded servers: \(mapped.map(\.name).joined(separator: ", "))")
            return mapped
        }

        let filtered = config.mcpServers
            .filter { requestedNames.contains($0.name) }
            .map(\.asMCPServer)
        uiTestMCPDiagnostics += "|result=loaded:\(filtered.map(\.name).joined(separator: ","))"
        print("[UI TEST MCP] loaded filtered servers: \(filtered.map(\.name).joined(separator: ", "))")
        return filtered
    }

    func publishUITestRefreshSummary(
        cache: [String: [MCPToolInfo]],
        health: [String: MCPServerHealthState]
    ) {
        guard ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MODE"] == "1" else { return }
        let summary = mcpServers.map { server in
            let healthText = switch health[server.id] ?? .unknown {
            case .healthy: "healthy"
            case .unhealthy: "unhealthy"
            case .unknown: "unknown"
            }
            let toolCount = cache[server.id]?.count ?? 0
            return "\(server.name):\(healthText):\(toolCount)"
        }.joined(separator: ",")

        if let refreshRange = uiTestMCPDiagnostics.range(of: "|refresh=") {
            uiTestMCPDiagnostics.removeSubrange(refreshRange.lowerBound ..< uiTestMCPDiagnostics.endIndex)
        }
        uiTestMCPDiagnostics += "|refresh=\(summary)"
    }

    func seedFallbackUITestMCPServerIfNeeded() {
        guard mcpServers.isEmpty else {
            uiTestMCPDiagnostics += "|fallback=existing:\(mcpServers.map(\.name).joined(separator: ","))"
            return
        }

        let seedServer = MCPServer(
            id: "ui-test-mcp-server",
            name: "UI Test MCP",
            transport: .httpSSE,
            enabled: true,
            url: "http://127.0.0.1:9999/mcp"
        )
        mcpServers = [seedServer]
        mcpToolCache["ui-test-mcp-server"] = [
            MCPToolInfo(
                name: "get_weather",
                description: "Get the weather",
                inputSchema: ["type": .string("object")]
            ),
            MCPToolInfo(
                name: "search",
                description: "Search the knowledge base",
                inputSchema: ["type": .string("object")]
            )
        ]
        mcpServerHealth["ui-test-mcp-server"] = .healthy
        uiTestMCPDiagnostics += "|fallback=seeded"
    }
}

// MARK: - Private Decodables

private struct UITestMCPConfig: Decodable {
    let mcpServers: [UITestMCPReferenceServer]

    private enum CodingKeys: String, CodingKey {
        case mcpServers = "mcp_servers"
    }
}

private struct UITestMCPReferenceServer: Decodable {
    let id: String
    let name: String
    let transport: String
    let enabled: Bool
    let url: String?
    let headers: [String: String]?
    let command: String?
    let arguments: [String]?
    let environment: [String: String]?
    let toolPrefix: String?

    var asMCPServer: MCPServer {
        MCPServer(
            id: id,
            name: name,
            transport: transport == "stdio" ? .stdio : .httpSSE,
            enabled: enabled,
            url: url,
            headers: headers ?? [:],
            command: command,
            arguments: arguments ?? [],
            environment: environment ?? [:],
            toolPrefix: toolPrefix ?? ""
        )
    }
}
