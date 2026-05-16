import PIChat
import SwiftUI

@MainActor
struct AgentChatView: View {
    @Environment(AppState.self) private var appState
    @State private var viewModel: AgentViewModel?
    @State private var currentSessionID: UUID?
    @State private var inputText = ""
    @State private var showModelPicker = false
    @State private var showChatSettings = false
    @State private var showFolderPicker = false
    @State private var inspectorPane: InspectorPane = .parameters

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
        }
        .task(id: appState.selectedSession?.id) {
            await validateAndAutoSelectModel()
        }
        .onChange(of: appState.selectedSession?.id) { _, _ in
            loadSelectedSession()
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
            ModelPickerView(
                modelName: Binding(
                    get: { selectedModelName },
                    set: {
                        updateSelectedModel($0)
                        UserDefaults.standard.set($0, forKey: "lastSelectedModel")
                    }
                ),
                serverURL: appState.providerBaseURL,
                modelPreferences: appState.modelPreferences
            )
            .frame(width: 340, height: 440)
        }
        .inspector(isPresented: $showChatSettings) {
            if let viewModel {
                ChatSettingsSheet(viewModel: viewModel, selectedPane: $inspectorPane)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    inspectorPane = .parameters
                    showChatSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .disabled(viewModel == nil)
                .accessibilityLabel("Chat Settings")
            }
        }
    }

    private var messagesArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    if let vm = viewModel {
                        let visibleMessages = displayedMessages(for: vm)
                        if visibleMessages.isEmpty, !vm.isStreaming {
                            emptyState
                        }
                        ForEach(visibleMessages) { message in
                            MessageBubble(message: message)
                                .id(message.id)
                        }
                        if vm.isStreaming {
                            streamingIndicator
                                .id("streaming")
                        }
                    } else {
                        emptyState
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 24)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: viewModel?.messages.count ?? 0) { _, _ in
                scrollToLast(proxy: proxy)
            }
            .onChange(of: viewModel?.currentReasoning) { _, _ in
                scrollToStreaming(proxy: proxy)
            }
            .onChange(of: viewModel?.currentResponse) { _, _ in
                scrollToStreaming(proxy: proxy)
            }
        }
    }

    @ViewBuilder
    private var streamingIndicator: some View {
        if let vm = viewModel {
            VStack(alignment: .leading, spacing: 8) {
                LiveStructuredBubble(
                    reasoning: vm.liveThinking,
                    content: vm.liveResponse,
                    isThinkingModel: vm.isThinkingModel
                )

                if let toolName = vm.currentToolName {
                    HStack(spacing: 6) {
                        Image(systemName: "hammer")
                            .font(.caption)
                        Text("Running: \(toolName)")
                            .font(.caption)
                        ProgressView()
                            .scaleEffect(0.7)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial.opacity(0.5), in: .rect(cornerRadius: 16))
                }
            }
        }
    }

    private var modelSelectorBar: some View {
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
                    Text(selectedModelName)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if viewModel?.isStreaming == true {
                    TypingIndicatorView()
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
        .background(.bar)
        .accessibilityIdentifier("Model Selector")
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
                if let session = appState.selectedSession {
                    viewModel = appState.agentViewModel(for: session)
                    currentSessionID = session.id
                } else {
                    viewModel = appState.makeAgentViewModel(for: selectedModelName)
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
            if let error = viewModel?.lastError, !error.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.caption)
                    Text(error).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer()
                    Button { viewModel?.clear() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary).font(.caption)
                    }.buttonStyle(.plain)
                }
            }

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
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .background {
            Rectangle()
                .fill(.bar)
                .overlay(alignment: .top) { Divider() }
        }
    }

    private var composerStatusRow: some View {
        HStack(spacing: 10) {
            Label(
                selectedModelName.isEmpty ? "No model selected" : shortModelName(selectedModelName),
                systemImage: "cpu"
            )
            .foregroundStyle(selectedModelName.isEmpty ? .secondary : .primary)

            Spacer(minLength: 12)

            Label(
                viewModel?.isStreaming == true ? "Generating" : "Cmd-Return sends",
                systemImage: viewModel?.isStreaming == true ? "ellipsis.message" : "command"
            )
            .foregroundStyle(.secondary)
        }
        .font(.caption)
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
                appState.saveSettings()
                rebuildViewModelPreservingMessages()
            }

            if appState.projectFolderURL != nil {
                Button {
                    appState.projectFolderURL = nil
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

            Spacer()

            if let vm = viewModel {
                Text("\(vm.messages.count) msgs")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
        }
    }

    private func shortModelName(_ id: String) -> String {
        id.components(separatedBy: "/").last ?? id
    }

    private func scrollToLast(proxy: ScrollViewProxy) {
        if let last = viewModel?.messages.last {
            withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
        }
    }

    private func scrollToStreaming(proxy: ScrollViewProxy) {
        withAnimation { proxy.scrollTo("streaming", anchor: .bottom) }
    }

    private func displayedMessages(for vm: AgentViewModel) -> [Message] {
        guard vm.isStreaming, let streamingMessageID = vm.streamingMessageID else {
            return vm.messages
        }
        return vm.messages.filter { $0.id != streamingMessageID }
    }

    private var selectedModelName: String {
        if let session = appState.selectedSession, !session.viewModel.selectedModel.isEmpty {
            return session.viewModel.selectedModel
        }
        if !appState.modelName.isEmpty {
            return appState.modelName
        }
        return UserDefaults.standard.string(forKey: "lastSelectedModel") ?? ""
    }

    private var projectLabel: String {
        appState.projectFolderURL?.lastPathComponent ?? "Project"
    }

    private func loadSelectedSession() {
        guard let session = appState.selectedSession else {
            viewModel = nil
            currentSessionID = nil
            return
        }
        let cached = appState.agentViewModel(for: session)
        appState.syncLegacySession(session, from: cached)
        viewModel = cached
        currentSessionID = session.id
        if !cached.modelID.isEmpty {
            appState.modelName = cached.modelID
        }
    }

    private func updateSelectedModel(_ modelID: String) {
        appState.modelName = modelID
        guard let session = appState.selectedSession else { return }
        session.viewModel.selectedModel = modelID

        if viewModel?.modelID == modelID {
            syncSelectedSession()
            return
        }

        let existingMessages = viewModel?.messages ?? appState.makeAgentViewModel(for: session).messages
        let newViewModel = appState.makeAgentViewModel(for: modelID)
        newViewModel.restoreSession(id: session.id, messages: existingMessages)
        viewModel = newViewModel
        currentSessionID = session.id
        syncSelectedSession()
    }

    // MARK: - Startup model validation

    /// Fetches the available model list and, if the currently selected model is absent
    /// (e.g. a stale test value), auto-corrects to the first favourite or first available.
    private func validateAndAutoSelectModel() async {
        let current = selectedModelName
        guard !current.isEmpty else { return }

        let baseURL = appState.providerBaseURL

        func fetchIDs(path: String) async -> [String] {
            guard let url = URL(string: "\(baseURL)\(path)") else { return [] }
            guard
                let (data, response) = try? await URLSession.shared.data(from: url),
                let http = response as? HTTPURLResponse,
                (200 ... 299).contains(http.statusCode) else { return [] }
            struct R: Decodable { var data: [M]?
                var models: [M]?
            }
            struct M: Decodable { var id: String }
            let decoded = try? JSONDecoder().decode(R.self, from: data)
            return ((decoded?.data ?? decoded?.models) ?? []).map(\.id)
        }

        async let localFetch = fetchIDs(path: "/models/local")
        async let remoteFetch = fetchIDs(path: "/models/remote")
        var local = await localFetch
        let remote = await remoteFetch

        if local.isEmpty, remote.isEmpty {
            local = await fetchIDs(path: "/v1/models")
        }

        let all = local + remote
        guard !all.isEmpty, !all.contains(current) else { return }

        let prefs = appState.modelPreferences
        let replacement = all.first(where: { prefs.isFavorite($0) }) ?? local.first ?? remote.first
        guard let replacement else { return }

        updateSelectedModel(replacement)
        UserDefaults.standard.set(replacement, forKey: "lastSelectedModel")
    }

    private func rebuildViewModelPreservingMessages() {
        guard let session = appState.selectedSession else { return }
        let existingMessages = viewModel?.messages ?? appState.makeAgentViewModel(for: session).messages
        let newViewModel = appState.makeAgentViewModel(for: session)
        newViewModel.restoreSession(id: session.id, messages: existingMessages)
        if let viewModel {
            newViewModel.temperature = viewModel.temperature
            newViewModel.maxTokens = viewModel.maxTokens
            newViewModel.systemPrompt = viewModel.systemPrompt
        }
        appState.agentViewModels[session.id] = newViewModel
        viewModel = newViewModel
        currentSessionID = session.id
        syncSelectedSession()
    }

    private func syncSelectedSession() {
        guard let session = appState.selectedSession, session.id == currentSessionID, let vm = viewModel else {
            return
        }
        appState.syncLegacySession(session, from: vm)
    }
}
