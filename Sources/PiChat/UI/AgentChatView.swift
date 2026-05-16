import PIChat
import SwiftUI

@MainActor
struct AgentChatView: View {
    private enum ConversationMode: String, CaseIterable, Identifiable {
        case agent
        case chat

        var id: Self { self }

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
    @State private var inspectorPane: InspectorPane = .parameters
    @State private var conversationMode: ConversationMode = .agent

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
    }

    private var messagesArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 20) {
                    if let vm = viewModel {
                        let runs = timelineRuns(for: vm)
                        let visibleMessages = displayedMessages(for: vm)
                        if visibleMessages.isEmpty, !vm.isStreaming {
                            emptyState
                        }

                        if conversationMode == .agent {
                            ForEach(runs) { run in
                                TimelineRunView(run: run)
                                    .id(run.id)
                            }
                        } else {
                            ForEach(visibleMessages) { message in
                                MessageBubble(message: message)
                                    .id(message.id)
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
                scrollToBottom(proxy: proxy)
            }
            .onChange(of: viewModel?.currentReasoning) { _, _ in
                scrollToBottom(proxy: proxy)
            }
            .onChange(of: viewModel?.currentResponse) { _, _ in
                scrollToBottom(proxy: proxy)
            }
            .onChange(of: viewModel?.currentToolName) { _, _ in
                scrollToBottom(proxy: proxy)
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
                        Text(selectedModelName)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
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
            .accessibilityIdentifier("Model Selector")

            Button {
                if showChatSettings {
                    showChatSettings = false
                } else {
                    inspectorPane = .parameters
                    showChatSettings = true
                }
            } label: {
                Image(systemName: "gearshape")
                    .font(.body)
                    .frame(width: 32, height: 32)
                    .background(Color.secondary.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(viewModel == nil)
            .accessibilityIdentifier("chat.settings")
            .accessibilityLabel("Settings")
        }
        .background(.bar)
        .padding(.trailing, 12)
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

            Picker("View Mode", selection: $conversationMode) {
                ForEach(ConversationMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 140)
            .accessibilityIdentifier("chat.viewMode")
        }
    }

    private func shortModelName(_ id: String) -> String {
        id.components(separatedBy: "/").last ?? id
    }

    private func scrollToBottom(proxy: ScrollViewProxy) {
        withAnimation { proxy.scrollTo("streaming", anchor: .bottom) }
    }

    private func timelineRuns(for vm: AgentViewModel) -> [AgentTimelineRun] {
        AgentTimelineBuilder.build(
            from: vm.messages,
            isStreaming: vm.isStreaming,
            currentToolName: vm.currentToolName,
            lastError: vm.lastError
        )
    }

    private func displayedMessages(for vm: AgentViewModel) -> [Message] {
        guard vm.isStreaming, let streamingMessageID = vm.streamingMessageID else {
            return vm.messages
        }
        return vm.messages.filter { $0.id != streamingMessageID }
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
            struct ModelListResponse: Decodable { var data: [ModelIdentifier]?
                var models: [ModelIdentifier]?
            }
            struct ModelIdentifier: Decodable { var id: String }
            let decoded = try? JSONDecoder().decode(ModelListResponse.self, from: data)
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

private extension AgentChatView {
    var selectedModelName: String {
        if let session = appState.selectedSession, !session.viewModel.selectedModel.isEmpty {
            return session.viewModel.selectedModel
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

private struct TimelineRunView: View {
    let run: AgentTimelineRun
    @State private var isExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.spring(response: 0.3)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Label(promptTitle, systemImage: "text.bubble")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Spacer()

                    Text("\(run.entries.count) event\(run.entries.count == 1 ? "" : "s")")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)

                    Image(systemName: "chevron.down")
                        .font(.caption2.bold())
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                }
                .padding(14)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("timeline.run.toggle")

            if isExpanded {
                VStack(alignment: .leading, spacing: 0) {
                    if let prompt = run.prompt {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Label("Prompt", systemImage: "person.crop.circle")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }

                            Text(promptText(from: prompt))
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .accessibilityIdentifier("timeline.run.prompt")
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.accentColor.opacity(0.06))
                    }

                    if !run.entries.isEmpty {
                        Divider()
                            .overlay(.white.opacity(0.12))

                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(run.entries.enumerated()), id: \.element.id) { idx, entry in
                                TimelineEntryRow(entry: entry)

                                if idx < run.entries.count - 1 {
                                    Divider()
                                        .padding(.vertical, 6)
                                }
                            }
                        }
                        .accessibilityIdentifier("timeline.run.entries")
                        .padding(14)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.06))
        }
    }

    private var promptTitle: String {
        guard let prompt = run.prompt else { return "Run" }
        let text = promptText(from: prompt).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "Run" }
        return String(text.prefix(60))
    }

    private func promptText(from message: Message) -> String {
        message.content.compactMap {
            if case let .text(content) = $0 { content.text } else { nil }
        }.joined()
    }
}

private struct TimelineEntryRow: View {
    let entry: AgentTimelineEntry
    @State private var isExpanded = false

    var body: some View {
        switch entry {
        case let .assistant(_, content, reasoning):
            assistantRow(content: content, reasoning: reasoning)

        case let .toolCall(_, name, arguments):
            expandableRow(label: name, systemImage: "hammer", detail: prettyPrinted(arguments))

        case let .toolResult(_, name, content):
            expandableRow(
                label: "\(name) result",
                systemImage: "arrow.triangle.merge",
                detail: content.isEmpty ? "(empty)" : content
            )

        case let .runningTool(_, name):
            HStack(spacing: 8) {
                ProgressView()
                    .scaleEffect(0.7)
                Label(name, systemImage: "hammer")
                    .font(.caption.weight(.medium))
                Spacer()
            }
            .foregroundStyle(.secondary)
            .padding(.vertical, 4)

        case .pendingAssistant:
            HStack(spacing: 8) {
                TypingIndicatorView()
                Text("Waiting for the model...")
                    .font(.caption)
                Spacer()
            }
            .foregroundStyle(.secondary)
            .padding(.vertical, 4)

        case let .error(_, content):
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Text(content)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Spacer()
            }
            .padding(.vertical, 4)
        }
    }

    private func assistantRow(content: String, reasoning: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Assistant", systemImage: "sparkles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)

            if let reasoning, !reasoning.isEmpty {
                Button {
                    withAnimation(.spring(response: 0.3)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "brain")
                            .font(.caption)
                        Text("Thinking")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.caption2.bold())
                            .rotationEffect(.degrees(isExpanded ? 0 : -90))
                    }
                    .foregroundStyle(.secondary)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)

                if isExpanded {
                    Text(reasoning)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            if !content.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    CodeBlockView(content: content)
                    CopyButton(text: content)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(.vertical, 4)
    }

    private func expandableRow(label: String, systemImage: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.spring(response: 0.3)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: systemImage)
                        .font(.caption)
                    Text(label)
                        .font(.caption.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption2.bold())
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                }
                .foregroundStyle(.secondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if isExpanded {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(.vertical, 4)
    }

    private func prettyPrinted(_ value: String) -> String {
        guard let data = value.data(using: .utf8) else {
            return value
        }

        guard let object = try? JSONSerialization.jsonObject(with: data) else {
            return value
        }

        guard let pretty = try? JSONSerialization.data(withJSONObject: object, options: .prettyPrinted) else {
            return value
        }

        guard let string = String(data: pretty, encoding: .utf8) else {
            return value
        }

        return string
    }
}
