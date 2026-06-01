import Foundation

// MARK: - MCP

public extension AppState {
    /// Connects to every enabled MCP server, fetches its tool list, and stores the result in `mcpActiveTools`.
    func refreshMCPTools(session: URLSession = .shared) async {
        var tools: [any Tool] = []
        var cache: [String: [MCPToolInfo]] = [:]
        var health: [String: MCPServerHealthState] = [:]

        func publishPartialState() {
            mcpToolCache = cache
            mcpServerHealth = health
            publishUITestRefreshSummary(cache: cache, health: health)
        }

        for server in mcpServers where server.enabled {
            do {
                guard let client = makeMCPClient(for: server, session: session) else {
                    health[server.id] = .unknown
                    publishPartialState()
                    continue
                }

                let infos = try await client.fetchTools()
                let prefix = resolvedToolPrefix(for: server)
                tools += infos.map { MCPClientTool(info: $0, client: client, prefix: prefix) }
                cache[server.id] = infos
                health[server.id] = .healthy
            } catch {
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
        rebuildAgentViewModelsForMCPToolChange()
        mcpToolRevision += 1
    }

    /// Validates an MCP server.
    /// - HTTP servers: connects via MCPClient and fetches the tool list.
    /// - stdio servers: launches the command and performs the same MCP handshake on stdin/stdout.
    func validateMCPServer(
        _ server: MCPServer,
        session: URLSession = .shared
    ) async throws -> [MCPToolInfo] {
        guard let client = makeMCPClient(for: server, session: session) else {
            throw MCPClientError.invalidResponse
        }
        return try await client.fetchTools()
    }
}

// MARK: - Provider Validation

public extension AppState {
    /// Validates that a provider endpoint is reachable and accepts requests.
    /// Skips validation in UI test mode to allow provider creation without a live server.
    func validateProvider(
        _ profile: ProviderProfile,
        authToken: String?,
        session: URLSession = .shared
    ) async throws {
        guard ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MODE"] != "1" else { return }
        guard let base = URL(string: profile.baseURL) else {
            throw ProviderValidationError.invalidURL
        }
        let probe = base.appendingPathComponent("models")
        var request = URLRequest(url: probe)
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = authToken, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        do {
            let (_, response) = try await session.data(for: request)
            guard
                let http = response as? HTTPURLResponse,
                (200 ... 299).contains(http.statusCode) else
            {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw ProviderValidationError.badResponse(code)
            }
        } catch let error as ProviderValidationError {
            throw error
        } catch {
            throw ProviderValidationError.unreachable(error.localizedDescription)
        }
    }
}

// MARK: - UI Test MCP

extension AppState {
    func configureForUITests() {
        uiTestMCPDiagnostics = "mode=1"

        if modelName.isEmpty {
            modelName = "ui-test-model"
        }

        let lastModel = UserDefaults.standard.string(forKey: "lastSelectedModel") ?? ""
        if lastModel.isEmpty {
            UserDefaults.standard.set(modelName, forKey: "lastSelectedModel")
        }

        if let importedServers = loadUITestMCPServers(), !importedServers.isEmpty {
            mcpServers = importedServers
            mcpToolCache = [:]
            mcpActiveTools = []
            mcpServerHealth = Dictionary(uniqueKeysWithValues: importedServers.map { ($0.id, .unknown) })
            uiTestMCPDiagnostics += "|servers=\(importedServers.map(\.name).joined(separator: ","))"
            Task { await refreshMCPTools() }
            return
        }

        // No explicit MCP config provided — clear any persisted servers
        // so UI tests see the predictable fallback seed.
        mcpServers = []
        mcpToolCache = [:]
        mcpActiveTools = []
        mcpServerHealth = [:]

        seedFallbackUITestMCPServerIfNeeded()
    }

    func loadUITestMCPServers() -> [MCPServer]? {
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
}

extension AppState {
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

    func makeMCPClient(for server: MCPServer, session: URLSession) -> MCPClient? {
        switch server.transport {
        case .httpSSE:
            guard let urlString = server.url, let url = URL(string: urlString) else { return nil }
            return MCPClient(url: url, headers: server.headers, session: session)
        case .stdio:
            #if os(macOS)
                guard let command = server.command, !command.isEmpty else { return nil }
                return MCPClient(
                    command: command,
                    arguments: server.arguments,
                    environment: server.environment,
                    session: session
                )
            #else
                return nil
            #endif
        }
    }

    func rebuildAgentViewModel(for session: AgentSession, ifNotStreaming: Bool) {
        guard let existing = agentViewModels[session.id] else { return }
        if ifNotStreaming, existing.isStreaming { return }

        let rebuilt = makeAgentViewModel(for: resolvedModelID(for: session), session: session)
        rebuilt.restoreSession(id: session.id, messages: existing.messages)
        rebuilt.temperature = existing.temperature
        rebuilt.maxTokens = existing.maxTokens
        rebuilt.systemPrompt = existing.systemPrompt
        rebuilt.projectPath = existing.projectPath
        agentViewModels[session.id] = rebuilt
    }

    func resolvedToolPrefix(for server: MCPServer) -> String {
        let trimmed = server.toolPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return MCPServer.sanitizedToolPrefix(trimmed)
        }
        return MCPServer.sanitizedToolPrefix(server.name)
    }

    func rebuildAgentViewModelsForMCPToolChange() {
        for session in sessions {
            rebuildAgentViewModel(for: session, ifNotStreaming: true)
        }
    }
}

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
