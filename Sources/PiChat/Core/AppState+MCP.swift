import Foundation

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
        mcpService.uiTestMCPDiagnostics = "mode=1"

        if modelName.isEmpty {
            modelName = "ui-test-model"
        }

        let lastModel = UserDefaults.standard.string(forKey: "lastSelectedModel") ?? ""
        if lastModel.isEmpty {
            UserDefaults.standard.set(modelName, forKey: "lastSelectedModel")
        }

        if let importedServers = mcpService.loadUITestMCPServers(), !importedServers.isEmpty {
            mcpService.mcpServers = importedServers
            mcpService.mcpToolCache = [:]
            mcpService.mcpActiveTools = []
            mcpService.mcpServerHealth = Dictionary(uniqueKeysWithValues: importedServers.map { ($0.id, .unknown) })
            mcpService.uiTestMCPDiagnostics += "|servers=\(importedServers.map(\.name).joined(separator: ","))"
            Task { await mcpService.refreshMCPTools() }
            return
        }

        // No explicit MCP config provided — clear any persisted servers
        // so UI tests see the predictable fallback seed.
        mcpService.mcpServers = []
        mcpService.mcpToolCache = [:]
        mcpService.mcpActiveTools = []
        mcpService.mcpServerHealth = [:]

        mcpService.seedFallbackUITestMCPServerIfNeeded()
    }
}

extension AppState {
    func rebuildAgentViewModel(for session: AgentSession, ifNotStreaming: Bool) {
        guard let existing = sessionService.agentViewModels[session.id] else { return }
        if ifNotStreaming, existing.isStreaming { return }

        let rebuilt = makeAgentViewModel(for: resolvedModelID(for: session), session: session)
        rebuilt.restoreSession(id: session.id, messages: existing.messages)
        rebuilt.temperature = existing.temperature
        rebuilt.maxTokens = existing.maxTokens
        rebuilt.systemPrompt = existing.systemPrompt
        rebuilt.projectPath = existing.projectPath
        sessionService.agentViewModels[session.id] = rebuilt
    }

    func rebuildAgentViewModelsForMCPToolChange() {
        for session in sessionService.sessions {
            rebuildAgentViewModel(for: session, ifNotStreaming: true)
        }
    }
}
