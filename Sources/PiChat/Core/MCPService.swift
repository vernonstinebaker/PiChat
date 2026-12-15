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

    /// Seconds to wait for one server's connect+tools/list before giving up
    /// on it and marking it unhealthy. Hung servers must never block the
    /// others (or the rest of the app).
    static let fetchTimeoutSeconds: UInt64 = 10

    /// Connects to every enabled MCP server in PARALLEL, fetches each tool
    /// list with a per-server timeout, and stores the combined result.
    public func refreshMCPTools(session: URLSession = .shared) async {
        let serverCount = mcpServers.count
        let enabledCount = mcpServers.filter(\.enabled).count
        mcpServiceLog.debug("refreshMCPTools started: \(serverCount) servers, \(enabledCount) enabled")

        let enabled = mcpServers.filter(\.enabled)
        // Clients are created up front on the MainActor; the fetches then run
        // concurrently off it. Each MCPClientTool keeps its client alive for
        // later tool calls.
        let targets: [(server: MCPServer, client: MCPClient?)] = enabled.map {
            ($0, makeMCPClient(for: $0, session: session))
        }

        var loaded: [String: [MCPToolInfo]] = [:]
        var resultClients: [String: MCPClient] = [:]
        var health: [String: MCPServerHealthState] = [:]

        await withTaskGroup(of: ServerFetchResult.self) { group in
            for target in targets {
                group.addTask {
                    await Self.fetchServer(target.server, client: target.client)
                }
            }
            for await result in group {
                if let infos = result.infos {
                    loaded[result.server.id] = infos
                    health[result.server.id] = .healthy
                    if let client = result.client {
                        resultClients[result.server.id] = client
                    }
                } else {
                    health[result.server.id] = result.client == nil ? .unknown : .unhealthy
                }
            }
        }

        var tools: [any Tool] = []
        var cache: [String: [MCPToolInfo]] = [:]
        for server in enabled {
            guard let infos = loaded[server.id], let client = resultClients[server.id] else { continue }
            let prefix = resolvedToolPrefix(for: server)
            tools += infos.map { MCPClientTool(info: $0, client: client, prefix: prefix) }
            cache[server.id] = infos
        }

        for server in mcpServers where !server.enabled {
            health[server.id] = .unknown
        }

        mcpActiveTools = tools
        mcpToolCache = cache
        mcpServerHealth = health
        publishUITestRefreshSummary(cache: cache, health: health)
        mcpToolRevision += 1
        onToolsChanged?()
        let revision = mcpToolRevision
        mcpServiceLog.debug("refreshMCPTools finished: \(tools.count) active MCP tools, revision \(revision)")
    }

    private struct ServerFetchResult: Sendable {
        let server: MCPServer
        let infos: [MCPToolInfo]?
        let client: MCPClient?
    }

    private static func fetchServer(_ server: MCPServer, client: MCPClient?) async -> ServerFetchResult {
        guard let client else {
            mcpServiceLog.error("refreshMCPTools could not create client for \(server.name, privacy: .public)")
            return ServerFetchResult(server: server, infos: nil, client: nil)
        }
        do {
            let infos = try await withFetchTimeout(client: client, serverName: server.name) {
                try await client.fetchTools()
            }
            mcpServiceLog.debug(
                "refreshMCPTools \(server.name, privacy: .public): loaded \(infos.count) tools"
            )
            return ServerFetchResult(server: server, infos: infos, client: client)
        } catch {
            mcpServiceLog
                .error(
                    "refreshMCPTools \(server.name, privacy: .public) failed: \(error.localizedDescription, privacy: .public)"
                )
            await client.terminate()
            return ServerFetchResult(server: server, infos: nil, client: client)
        }
    }

    /// Races `operation` against the fetch timeout. On timeout the client is
    /// terminated so its stdio reader unblocks and the abandoned task exits.
    private static func withFetchTimeout(
        client: MCPClient,
        serverName: String,
        _ operation: @escaping @Sendable () async throws -> [MCPToolInfo]
    ) async throws -> [MCPToolInfo] {
        try await withThrowingTaskGroup(of: [MCPToolInfo].self) { group in
            group.addTask { try await operation() }
            group.addTask { [timeout = fetchTimeoutSeconds] in
                try await Task.sleep(nanoseconds: timeout * 1_000_000_000)
                await client.terminate()
                throw MCPClientError.processError("\(serverName) did not respond within \(timeout)s")
            }
            guard let first = try await group.next() else {
                throw MCPClientError.invalidResponse
            }
            group.cancelAll()
            return first
        }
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
        switch server.transportConfig {
        case let .http(urlString, headers):
            guard let url = URL(string: urlString) else { return nil }
            return MCPClient(url: url, headers: headers, session: session)
        case let .stdio(command, arguments, environment):
            guard !command.isEmpty else { return nil }
            return MCPClient(
                command: command,
                arguments: arguments,
                environment: environment,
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
