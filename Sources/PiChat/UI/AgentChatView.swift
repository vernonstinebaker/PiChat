import PiChat
import SwiftUI

enum AgentConversationMode: String, CaseIterable, Identifiable {
    case agent
    case chat

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .agent: "Agent"
        case .chat: "Chat"
        }
    }
}

@MainActor
struct AgentChatView: View {
    @Environment(AppState.self) private var appState
    @State private var viewModel: AgentViewModel?
    @State private var currentSessionID: UUID?
    @State private var inputText = ""
    @State private var showModelPicker = false
    @State private var showChatSettings = false
    @State private var showFolderPicker = false
    @State private var conversationMode: AgentConversationMode = .agent
    @State private var frozenRuns: [AgentTimelineRun] = []
    @State private var lastFrozenCount = 0
    @State private var lastFrozenStreaming = false

    var body: some View {
        VStack(spacing: 0) {
            AgentChatHeader(
                selectedModelName: selectedModelName,
                selectedProviderProfile: selectedProviderProfile,
                viewModel: viewModel,
                showModelPicker: $showModelPicker,
                showChatSettings: $showChatSettings,
                onModelSelected: { loadSelectedSession() }
            )
            Divider()
            AgentChatTranscript(
                viewModel: viewModel,
                frozenRuns: frozenRuns,
                mode: conversationMode,
                onRefreshFrozenRuns: { refreshFrozenRuns() }
            )
            Divider()
            AgentChatComposer(
                viewModel: viewModel,
                inputText: $inputText,
                selectedModelName: selectedModelName,
                selectedEndpointHost: selectedEndpointHost,
                conversationMode: $conversationMode,
                showFolderPicker: $showFolderPicker,
                canSend: canSend,
                onSendOrStop: { sendOrStop() },
                onReloadSession: { loadSelectedSession() },
                onRebuildViewModel: { rebuildViewModelPreservingMessages() }
            )
        }
        .onAppear {
            loadSelectedSession()
            refreshFrozenRuns()
        }
        .task(id: appState.sessionService.selectedSession?.id) {
            await validateAndAutoSelectModel()
        }
        .onChange(of: appState.sessionService.selectedSession?.id) { _, _ in
            loadSelectedSession()
        }
        .onChange(of: appState.sessionService.selectedSession?.selectedProviderID) { _, _ in
            loadSelectedSession()
            Task {
                await validateAndAutoSelectModel()
            }
        }
        .onChange(of: appState.mcpService.mcpToolRevision) { _, _ in
            reloadViewModelForMCPToolChange()
        }
        .onChange(of: viewModel?.messages.count ?? 0) { _, _ in
            syncSelectedSession()
        }
        .onChange(of: viewModel?.isStreaming ?? false) { _, isStreaming in
            if !isStreaming {
                syncSelectedSession()
            }
        }
        .sheet(isPresented: $showModelPicker) {
            AgentChatModelPicker(
                selectedModelName: selectedModelName,
                selectedProviderProfile: selectedProviderProfile,
                onModelSelected: { loadSelectedSession() }
            )
        }
    }
}

private extension AgentChatView {
    var canSend: Bool {
        !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !(viewModel?.isStreaming ?? false)
    }

    func sendOrStop() {
        if let vm = viewModel, vm.isStreaming {
            vm.stop()
            syncSelectedSession()
        } else {
            guard canSend else { return }
            guard !selectedModelName.isEmpty else {
                showModelPicker = true
                return
            }
            let text = inputText.trimmingCharacters(in: .newlines)
            inputText = ""
            prepareViewModelForSend()
            viewModel?.send(text)
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                syncSelectedSession()
            }
        }
    }

    func prepareViewModelForSend() {
        if viewModel == nil {
            if let session = appState.sessionService.selectedSession {
                viewModel = appState.agentViewModel(for: session)
                currentSessionID = session.id
            } else {
                viewModel = appState.makeAgentViewModel(for: selectedModelName)
            }
        } else if let session = appState.sessionService.selectedSession, viewModel?.isStreaming != true {
            let latest = appState.agentViewModel(for: session)
            if latest !== viewModel {
                viewModel = latest
                currentSessionID = session.id
            }
        }
    }

    func shortModelName(_ id: String) -> String {
        id.components(separatedBy: "/").last ?? id
    }

    func loadSelectedSession() {
        guard let session = appState.sessionService.selectedSession else {
            viewModel = nil
            currentSessionID = nil
            return
        }
        let cached = appState.agentViewModel(for: session)
        appState.syncSession(session, from: cached)
        viewModel = cached
        currentSessionID = session.id
        if !cached.modelID.isEmpty {
            appState.modelName = cached.modelID
        }
        lastFrozenCount = -1
        refreshFrozenRuns()
    }

    // MARK: - Startup model validation

    /// Fetches the available model list and, if the currently selected model is absent
    /// (e.g. a stale test value), auto-corrects to the first favourite or first available.
    func validateAndAutoSelectModel() async {
        if ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MODE"] == "1" {
            return
        }

        let current = selectedModelName
        guard !current.isEmpty, let providerProfile = selectedProviderProfile else { return }
        let catalog = try? await ModelCatalogService().fetchCatalog(
            for: providerProfile,
            authToken: appState.providerService.authToken(for: providerProfile.id)
        )
        guard
            let catalog,
            let replacement = appState.preferredModelID(for: catalog, currentModelID: current),
            replacement != current else { return }

        appState.selectModel(replacement, providerID: providerProfile.id)
        loadSelectedSession()
    }

    func rebuildViewModelPreservingMessages() {
        guard let session = appState.sessionService.selectedSession else { return }
        let existingMessages = viewModel?.messages ?? appState.makeAgentViewModel(for: session).messages
        let existingContext = viewModel?.contextSnapshot
        let newViewModel = appState.makeAgentViewModel(for: session)
        newViewModel.restoreSession(id: session.id, messages: existingMessages, context: existingContext)
        if let viewModel {
            newViewModel.temperature = viewModel.temperature
            newViewModel.maxTokens = viewModel.maxTokens
            newViewModel.systemPrompt = viewModel.systemPrompt
        }
        appState.sessionService.agentViewModels[session.id] = newViewModel
        viewModel = newViewModel
        currentSessionID = session.id
        syncSelectedSession()
    }

    func reloadViewModelForMCPToolChange() {
        guard let session = appState.sessionService.selectedSession else { return }

        if viewModel?.isStreaming == true {
            return
        }

        let cached = appState.agentViewModel(for: session)
        appState.syncSession(session, from: cached)
        viewModel = cached
        currentSessionID = session.id
    }

    func syncSelectedSession() {
        guard
            let session = appState.sessionService.selectedSession,
            session.id == currentSessionID,
            let vm = viewModel else
        {
            return
        }
        appState.syncSession(session, from: vm)
    }

    func refreshFrozenRuns() {
        guard let vm = viewModel else {
            frozenRuns = []
            lastFrozenCount = 0
            lastFrozenStreaming = false
            return
        }
        let count = vm.messages.count
        guard
            ChatTranscriptLayout.shouldRefreshFrozenRuns(
                previousCount: lastFrozenCount,
                count: count,
                wasStreaming: lastFrozenStreaming,
                isStreaming: vm.isStreaming
            ) else { return }
        lastFrozenCount = count
        lastFrozenStreaming = vm.isStreaming
        frozenRuns = ChatTranscriptLayout.frozenTimelineRuns(
            messages: vm.messages,
            isStreaming: vm.isStreaming,
            streamingID: vm.streamingMessageID,
            loopObservations: vm.recentLoopObservations
        )
    }

    var selectedProviderProfile: ProviderProfile? {
        appState.resolvedProviderProfile(for: appState.sessionService.selectedSession)
    }

    var selectedEndpointHost: String? {
        guard
            let profile = selectedProviderProfile,
            let url = URL(string: profile.baseURL),
            let host = url.host else { return nil }
        return url.port.map { "\(host):\($0)" } ?? host
    }

    var selectedModelName: String {
        if let session = appState.sessionService.selectedSession, !session.selectedModel.isEmpty {
            return session.selectedModel
        }
        if !appState.modelName.isEmpty {
            return appState.modelName
        }
        return UserDefaults.standard.string(forKey: "lastSelectedModel") ?? ""
    }
}
