import PiChat
import SwiftUI

@MainActor
struct AgentChatView: View {
    private enum ConversationMode: String, CaseIterable, Identifiable {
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

    @Environment(AppState.self) private var appState
    @State private var viewModel: AgentViewModel?
    @State private var currentSessionID: UUID?
    @State private var inputText = ""
    @State private var showModelPicker = false
    @State private var showChatSettings = false
    @State private var showFolderPicker = false
    @State private var conversationMode: ConversationMode = .agent
    @State private var frozenRuns: [AgentTimelineRun] = []
    @State private var lastFrozenCount = 0
    @State private var lastFrozenStreaming = false

    var body: some View {
        VStack(spacing: 0) {
            modelSelectorBar
            Divider()
            messagesArea
            Divider()
            inputArea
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
            modelPickerSheet
        }
    }
}

private extension AgentChatView {
    private var modelPickerSheet: some View {
        let modelBinding = Binding(
            get: { selectedModelName },
            set: {
                updateSelectedModel($0)
                UserDefaults.standard.set($0, forKey: "lastSelectedModel")
            }
        )
        let providerID = selectedProviderProfile?.id ?? appState.providerService.providerProfiles.first?.id ?? ""
        return ModelPickerView(
            modelName: modelBinding,
            preferredModelID: { catalog, currentModelID in
                appState.preferredModelID(for: catalog, currentModelID: currentModelID)
            },
            providerProfiles: appState.providerService.providerProfiles,
            authTokenProvider: { appState.cachedAuthToken(for: $0) },
            modelPreferences: appState.modelPreferences,
            currentProviderID: providerID,
            onProviderSwitch: { providerID in
                if let session = appState.sessionService.selectedSession {
                    appState.selectProviderProfile(providerID, for: session)
                }
            },
            cachedCatalogs: appState.cachedModelCatalogs,
            onCatalogsUpdated: { appState.cachedModelCatalogs = $0 }
        )
        .frame(width: 340, height: 440)
    }

    private var messagesArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 20) {
                    if let vm = viewModel {
                        let visibleMessages = ChatTranscriptLayout.frozenMessages(
                            vm.messages,
                            isStreaming: vm.isStreaming,
                            streamingID: vm.streamingMessageID
                        )
                        if visibleMessages.isEmpty, !vm.isStreaming {
                            emptyState
                        }

                        if conversationMode == .agent {
                            ForEach(Array(frozenRuns.enumerated()), id: \.element.id) { runIndex, run in
                                TimelineRunView(
                                    run: run,
                                    isMostRecentRun: runIndex == frozenRuns.indices.last && !vm.isStreaming
                                )
                                .id(run.id)
                            }
                            if vm.isStreaming {
                                liveAssistantFooter(vm: vm)
                            }
                        } else {
                            ForEach(visibleMessages) { message in
                                MessageBubble(message: message)
                                    .id(message.id)
                            }
                            if vm.isStreaming {
                                liveAssistantFooter(vm: vm)
                            }
                        }
                    } else {
                        emptyState
                    }

                    Color.clear
                        .frame(height: 1)
                        .id("streaming")
                }
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 24)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: viewModel?.messages.count ?? 0) { _, _ in
                refreshFrozenRuns()
                withAnimation { proxy.scrollTo("streaming", anchor: .bottom) }
            }
            .onChange(of: viewModel?.recentLoopObservations.count ?? 0) { _, _ in
                refreshFrozenRuns()
            }
            .onChange(of: viewModel?.isStreaming ?? false) { _, isStreaming in
                refreshFrozenRuns()
                if isStreaming {
                    proxy.scrollTo("streaming", anchor: .bottom)
                } else {
                    withAnimation { proxy.scrollTo("streaming", anchor: .bottom) }
                }
            }
        }
    }

    private var modelSelectorBar: some View {
        HStack(spacing: 12) {
            Button {
                showModelPicker = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "cpu")
                        .foregroundStyle(.secondary)
                        .font(.caption)

                    if selectedModelName.isEmpty {
                        Text("Select Model")
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(selectedProviderProfile?.name ?? "")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text(shortModelName(selectedModelName))
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                    }

                    Spacer()

                    if viewModel?.isStreaming == true {
                        TypingIndicatorView()
                    }

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("Model Selector")

            Button {
                showChatSettings.toggle()
            } label: {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.body)
                    .frame(width: 32, height: 32)
                    .background(
                        showChatSettings
                            ? Color.accentColor.opacity(0.15)
                            : Color.secondary.opacity(0.12),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .disabled(viewModel == nil)
            .accessibilityIdentifier("chat.settings")
            .accessibilityLabel("Session Settings")
            .popover(isPresented: $showChatSettings, arrowEdge: .top) {
                if let viewModel {
                    ChatSettingsPopover(viewModel: viewModel)
                }
            }
        }
        .padding(.horizontal, 12)
        .background(.bar)
    }

    private var emptyState: some View {
        ContentUnavailableView(
            "Start a Conversation",
            systemImage: "bubble.left.and.bubble.right",
            description: Text("Send a message to begin")
        )
        .padding(.vertical, 90)
    }

    private var canSend: Bool {
        !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !(viewModel?.isStreaming ?? false)
    }

    private func sendOrStop() {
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
            viewModel?.send(text)
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                syncSelectedSession()
            }
        }
    }

    private var inputArea: some View {
        VStack(spacing: 10) {
            if let errorMessage = viewModel?.lastError {
                errorBanner(errorMessage)
            }
            VStack(spacing: 10) {
                composerStatusRow

                HStack(alignment: .bottom, spacing: 10) {
                    TextField("Send a message to the model…", text: $inputText, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1 ... 6)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                        .onSubmit { sendOrStop() }
                        .accessibilityIdentifier("chat.input")

                    Button {
                        sendOrStop()
                    } label: {
                        Image(systemName: viewModel?.isStreaming == true ? "stop.fill" : "arrow.up")
                            .font(.body.bold())
                            .frame(width: 38, height: 38)
                            .background(
                                viewModel?.isStreaming == true
                                    ? Color.red
                                    : (canSend ? Color.accentColor : Color.secondary.opacity(0.15)),
                                in: Circle()
                            )
                            .foregroundStyle(
                                viewModel?.isStreaming == true ? .white : (canSend ? .white : .secondary)
                            )
                    }
                    .disabled(!canSend && viewModel?.isStreaming != true)
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: [.command])
                    .accessibilityIdentifier("chat.send")
                }

                composerFooterRow
            }
            .padding(12)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.secondary.opacity(0.06))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                    }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .background {
            Rectangle()
                .fill(.bar)
                .overlay(alignment: .top) { Divider() }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 2) {
                Text("Request failed")
                    .font(.caption.weight(.semibold))
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            Button {
                viewModel?.dismissError()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("chat.errorBanner.dismiss")
        }
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.yellow.opacity(0.12))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.yellow.opacity(0.35), lineWidth: 1)
                }
        }
        .accessibilityIdentifier("chat.errorBanner")
    }

    private var composerStatusRow: some View {
        HStack(spacing: 10) {
            Label(
                selectedModelName.isEmpty ? "No model selected" : shortModelName(selectedModelName),
                systemImage: "cpu"
            )
            .foregroundStyle(selectedModelName.isEmpty ? .secondary : .primary)

            if let endpoint = selectedEndpointHost {
                Text(endpoint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if let vm = viewModel, vm.effectiveContextWindow > 0 {
                tokenUsageBadge(vm: vm)
            }

            Spacer(minLength: 12)

            if viewModel?.isStreaming == true {
                // Long tool fan-outs otherwise look like a hang; name what's
                // running so the turn's activity is visible in the chat.
                let toolName = viewModel?.currentToolName
                Label(
                    toolName.map { "Running \($0)…" } ?? "Generating",
                    systemImage: "wrench.and.screwdriver"
                )
                .foregroundStyle(.secondary)
            } else {
                Label("Cmd-Return sends", systemImage: "command")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
    }

    private func tokenUsageBadge(vm: AgentViewModel) -> some View {
        // Format: current sitting's context use / context window / complete
        // session total (includes everything compaction folded away).
        let usedTokens = vm.contextTokensUsed
        let window = vm.effectiveContextWindow
        let percent = Double(usedTokens) / Double(window)
        let color: Color = percent > 0.95 ? .red : (percent > 0.8 ? .orange : .secondary)
        let cacheHelp = cacheHelpText(for: vm.lastUsage)
        return Label(
            "\(formatTokenCount(usedTokens)) / \(formatTokenCount(window)) \(formatTokenCount(vm.sessionTokensTotal))",
            systemImage: "chart.bar.xaxis"
        )
        .foregroundStyle(color)
        .monospacedDigit()
        .accessibilityIdentifier("chat.tokenUsage")
        .help(cacheHelp)
        .accessibilityValue(cacheHelp)
        .overlay {
            Text(cacheHelp)
                .accessibilityIdentifier("chat.cachedTokens")
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(cacheHelp.isEmpty)
        }
    }

    private func cacheHelpText(for usage: ChatUsage?) -> String {
        guard let usage else { return "" }
        let percent = usage.promptTokens == 0
            ? 0
            : Int((Double(usage.cachedTokens) / Double(usage.promptTokens)) * 100)
        return "cached \(usage.cachedTokens) / prompt \(usage.promptTokens) (\(percent)%) · \(usage.toolSchemaCount) schemas"
    }

    private func formatTokenCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return "\(count / 1_000_000)M"
        } else if count >= 1000 {
            return "\(count / 1000)K"
        }
        return "\(count)"
    }

    private var composerFooterRow: some View {
        HStack(spacing: 12) {
            Button {
                showFolderPicker = true
            } label: {
                Label(
                    projectLabel,
                    systemImage: appState.projectFolderURL == nil ? "folder.badge.plus" : "folder"
                )
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    appState.projectFolderURL == nil
                        ? Color.secondary.opacity(0.08)
                        : Color.accentColor.opacity(0.14),
                    in: Capsule()
                )
                .foregroundStyle(appState.projectFolderURL == nil ? .secondary : Color.accentColor)
                .lineLimit(1)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("Project")
            .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
                guard case let .success(url) = result else { return }
                appState.projectFolderURL = url
                appState.reloadSubAgentDefinitions()
                appState.saveSettings()
                rebuildViewModelPreservingMessages()
            }

            if appState.projectFolderURL != nil {
                Button {
                    appState.projectFolderURL = nil
                    appState.reloadSubAgentDefinitions()
                    appState.saveSettings()
                    rebuildViewModelPreservingMessages()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear attached project")
            }

            Button {
                conversationMode = conversationMode == .agent ? .chat : .agent
            } label: {
                Label(conversationMode.title, systemImage: conversationMode == .agent ? "sparkles" : "bubble.left")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        conversationMode == .agent
                            ? Color.accentColor.opacity(0.14)
                            : Color.secondary.opacity(0.08),
                        in: Capsule()
                    )
                    .foregroundStyle(conversationMode == .agent ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("chat.viewMode")

            Spacer()

            if let vm = viewModel {
                Text("\(vm.messages.count) msgs")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .accessibilityIdentifier("chat.messageCount")
            }
        }
    }

    private func liveAssistantFooter(vm: AgentViewModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !vm.liveThinking.isEmpty {
                ThinkingBubble(
                    content: vm.liveThinking,
                    copyText: vm.liveThinking,
                    collapsible: !vm.liveResponse.isEmpty
                )
            }
            if !vm.liveResponse.isEmpty {
                AssistantTextBubble(text: vm.liveResponse, isLive: true)
            }
            if let tool = vm.currentToolName {
                Label(tool, systemImage: "wrench.and.screwdriver")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func refreshFrozenRuns() {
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

    private func shortModelName(_ id: String) -> String {
        id.components(separatedBy: "/").last ?? id
    }

    private func loadSelectedSession() {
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

    private func updateSelectedModel(_ modelID: String) {
        appState.modelName = modelID
        guard let session = appState.sessionService.selectedSession else { return }
        session.selectedModel = modelID

        if viewModel?.modelID == modelID {
            syncSelectedSession()
            return
        }

        let existingMessages = viewModel?.messages ?? appState.makeAgentViewModel(for: session).messages
        let existingContext = viewModel?.contextSnapshot
        let newViewModel = appState.makeAgentViewModel(for: modelID, session: session)
        newViewModel.restoreSession(id: session.id, messages: existingMessages, context: existingContext)
        viewModel = newViewModel
        appState.sessionService.agentViewModels[session.id] = newViewModel
        currentSessionID = session.id
        syncSelectedSession()
    }

    // MARK: - Startup model validation

    /// Fetches the available model list and, if the currently selected model is absent
    /// (e.g. a stale test value), auto-corrects to the first favourite or first available.
    private func validateAndAutoSelectModel() async {
        if ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MODE"] == "1" {
            return
        }

        let current = selectedModelName
        guard !current.isEmpty else { return }

        guard let providerProfile = selectedProviderProfile else { return }
        let catalog = try? await ModelCatalogService().fetchCatalog(
            for: providerProfile,
            authToken: appState.providerService.authToken(for: providerProfile.id)
        )
        guard
            let catalog,
            let replacement = appState.preferredModelID(for: catalog, currentModelID: current) else { return }
        guard replacement != current else { return }

        updateSelectedModel(replacement)
        UserDefaults.standard.set(replacement, forKey: "lastSelectedModel")
    }

    private func rebuildViewModelPreservingMessages() {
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

    private func reloadViewModelForMCPToolChange() {
        guard let session = appState.sessionService.selectedSession else { return }

        if viewModel?.isStreaming == true {
            return
        }

        let cached = appState.agentViewModel(for: session)
        appState.syncSession(session, from: cached)
        viewModel = cached
        currentSessionID = session.id
    }

    private func syncSelectedSession() {
        guard
            let session = appState.sessionService.selectedSession,
            session.id == currentSessionID,
            let vm = viewModel else
        {
            return
        }
        appState.syncSession(session, from: vm)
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

    var projectLabel: String {
        appState.projectFolderURL?.lastPathComponent ?? "Project"
    }
}
