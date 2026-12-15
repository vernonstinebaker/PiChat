import Foundation

public extension AppState {
    func refreshModelCatalogs() async {
        for profile in providerService.providerProfiles {
            let token = providerService.authToken(for: profile.id)
            do {
                let catalog = try await ModelCatalogService().fetchCatalog(for: profile, authToken: token)
                cachedModelCatalogs[profile.id] = catalog
            } catch {
                agentLog.error("Catalog refresh failed for \(profile.id): \(error.localizedDescription)")
            }
        }
    }

    func modelCount(for providerID: String) -> Int {
        guard let catalog = cachedModelCatalogs[providerID] else { return 0 }
        return catalog.local.count + catalog.remote.count
    }

    func makeAgentProvider(for modelID: String, session: AgentSession? = nil) -> any Provider {
        providerService.makeProvider(
            for: modelID,
            session: session,
            providerBaseURL: providerBaseURL,
            requestTimeout: requestTimeout
        )
    }

    var isProjectTrusted: Bool {
        guard let projectFolderURL else { return false }
        return ProjectTrust.isTrusted(projectFolderURL, in: AppSettings.trustedProjectPaths(in: defaults))
    }

    func setProjectTrust(_ trusted: Bool) {
        guard let projectFolderURL else { return }
        let canonical = ProjectTrust.canonicalPath(for: projectFolderURL)
        var paths = AppSettings.trustedProjectPaths(in: defaults)
        if trusted {
            guard !ProjectTrust.isTrusted(projectFolderURL, in: paths) else { return }
            paths.append(canonical)
        } else {
            let remaining = paths.filter {
                ProjectTrust.canonicalPath(for: URL(fileURLWithPath: $0)) != canonical
            }
            guard remaining.count != paths.count else { return }
            paths = remaining
        }
        AppSettings.setTrustedProjectPaths(paths, in: defaults)
        saveSettings()
        reloadSubAgentDefinitions()
        sessionService.rebuildAllViewModelsForToolChange()
    }

    func reloadSubAgentDefinitions() {
        guard let projectURL = projectFolderURL else {
            subAgentDefinitions = []
            projectInstructionsBlocked = false
            return
        }
        guard isProjectTrusted else {
            subAgentDefinitions = []
            projectInstructionsBlocked = true
            return
        }
        projectInstructionsBlocked = false
        let agentsURL = projectURL.appendingPathComponent("AGENTS.md")
        if
            let data = try? Data(contentsOf: agentsURL),
            let markdown = String(data: data, encoding: .utf8)
        {
            subAgentDefinitions = SubAgentLoader.parse(markdown)
        } else {
            subAgentDefinitions = []
        }
    }

    func authToken(for providerID: String) -> String? {
        providerService.authToken(for: providerID)
    }

    func cachedAuthToken(for providerID: String) -> String? {
        providerService.cachedAuthToken(for: providerID)
    }

    func setAuthToken(_ token: String?, for providerID: String) {
        providerService.setAuthToken(token, for: providerID)
    }

    func saveProviderProfile(_ profile: ProviderProfile, authToken: String?, catalog: ModelCatalog? = nil) {
        providerService.saveProviderProfile(profile, authToken: authToken)
        if let catalog {
            cachedModelCatalogs[profile.id] = catalog
        }
        providerBaseURL = providerService.currentProviderProfile()?.baseURL ?? providerBaseURL
        saveSettings()
    }

    @discardableResult
    func deleteProviderProfile(_ providerID: String) -> Bool {
        let oldProfiles = providerService.providerProfiles
        providerService.deleteProviderProfile(providerID)
        guard oldProfiles.count != providerService.providerProfiles.count else { return false }

        let fallbackProviderID = providerService.providerProfiles[0].id
        for session in sessionService.sessions where session.selectedProviderID == providerID {
            selectProviderProfile(fallbackProviderID, for: session)
        }

        // Sessions with an empty selectedProviderID inherited the deleted
        // profile via app-level selection; their cached view models still
        // target the dead provider and must be rebuilt onto the fallback.
        sessionService.rebuildAllViewModelsForToolChange()

        providerBaseURL = providerService.currentProviderProfile()?.baseURL ?? providerBaseURL
        saveSettings()
        return true
    }

    func moveProviderProfile(from source: IndexSet, to destination: Int) {
        providerService.moveProviderProfile(from: source, to: destination)
        saveSettings()
    }

    func saveMCPServer(_ server: MCPServer) {
        mcpService.saveMCPServer(server)
        saveSettings()
    }

    func deleteMCPServer(_ id: String) {
        mcpService.deleteMCPServer(id)
        saveSettings()
    }

    func resolvedProviderProfile(for session: AgentSession?) -> ProviderProfile? {
        providerService.resolvedProviderProfile(for: session)
    }

    func defaultProviderIDForNewSession() -> String {
        providerService.defaultProviderIDForNewSession()
    }

    func resolvedContextWindow(for modelID: String, profileID: String? = nil) -> Int {
        if let profileID, let catalog = cachedModelCatalogs[profileID] {
            return catalog.resolvedContextWindow(for: modelID)
        }
        for catalog in cachedModelCatalogs.values where catalog.contextLengths[modelID] != nil {
            return catalog.resolvedContextWindow(for: modelID)
        }
        return ModelCatalog().resolvedContextWindow(for: modelID)
    }

    func preferredModelID(for catalog: ModelCatalog, currentModelID: String) -> String? {
        let allModels = catalog.local + catalog.remote
        guard !allModels.isEmpty else { return nil }

        if !currentModelID.isEmpty, allModels.contains(currentModelID) {
            return currentModelID
        }

        return allModels.first(where: { modelPreferences.isFavorite($0) })
            ?? catalog.local.first
            ?? catalog.remote.first
    }

    func selectProviderProfile(_ providerID: String, for session: AgentSession) {
        guard providerService.providerProfiles.contains(where: { $0.id == providerID }) else { return }
        session.selectedProviderID = providerID
        providerService.selectProviderProfile(providerID)

        rebuildAgentViewModel(for: session, ifNotStreaming: true)

        saveSession(session)
    }
}

extension AppState {
    func setupSessionServiceFactory() {
        sessionService.makeViewModel = { @MainActor [weak self] session in
            guard let self else {
                let provider = UITestProvider(modelID: session.selectedModel)
                let agent = Agent(
                    provider: provider,
                    tools: ToolRegistry(tools: []),
                    config: AgentConfig(systemPrompt: "", temperature: 0.7, maxTokens: 8192)
                )
                return AgentViewModel(agent: agent, systemPrompt: "", temperature: 0.7, maxTokens: 8192)
            }
            return makeAgentViewModel(for: resolvedModelID(for: session), session: session)
        }
    }
}
