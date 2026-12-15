import Foundation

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
            transportConfig: .http(url: "http://127.0.0.1:9999/mcp", headers: [:]),
            enabled: true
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
        let config: MCPTransportConfig = if transport == "stdio" {
            .stdio(
                command: command ?? "",
                arguments: arguments ?? [],
                environment: environment ?? [:]
            )
        } else {
            .http(url: url ?? "", headers: headers ?? [:])
        }
        return MCPServer(
            id: id,
            name: name,
            transportConfig: config,
            enabled: enabled,
            toolPrefix: toolPrefix ?? ""
        )
    }
}
