import PIChat
import SwiftUI

@MainActor
struct AgentChatView: View {
    @Environment(AppState.self) private var appState
    @State private var viewModel: AgentViewModel?
    @State private var currentSessionID: UUID?
    @State private var inputText = ""
    @State private var showModelPicker = false
    @State private var showToolsSheet = false
    @State private var showFolderPicker = false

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
        .sheet(isPresented: $showToolsSheet) {
            if let viewModel {
                ChatToolsSheet(viewModel: viewModel)
                    .environment(appState)
                    .frame(minWidth: 460, minHeight: 360)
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
            let text = inputText
            inputText = ""
            if viewModel == nil {
                if let session = appState.selectedSession {
                    viewModel = appState.makeAgentViewModel(for: session)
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
        VStack(spacing: 8) {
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

            HStack(alignment: .bottom, spacing: 8) {
                TextField("Send a message…", text: $inputText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1 ... 8)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .accessibilityIdentifier("chat.input")
                    .onSubmit { sendOrStop() }

                Button {
                    sendOrStop()
                } label: {
                    Image(systemName: viewModel?.isStreaming == true ? "stop.fill" : "arrow.up")
                        .font(.body.bold())
                        .frame(width: 28, height: 28)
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
                .buttonStyle(.plain)
                .disabled(!canSend && viewModel?.isStreaming != true)
                .keyboardShortcut(.return, modifiers: [.command])
                .accessibilityIdentifier("chat.send")
            }

            HStack {
                Button {
                    showToolsSheet = true
                } label: {
                    Label("Settings", systemImage: "slider.horizontal.3")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.08), in: Capsule())
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("Settings")

                Button {
                    showFolderPicker = true
                } label: {
                    Label(projectLabel, systemImage: appState.projectFolderURL == nil ? "folder" : "folder.fill")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            appState.projectFolderURL == nil ? Color.secondary.opacity(0.08) : Color.accentColor
                                .opacity(0.16),
                            in: Capsule()
                        )
                        .foregroundStyle(appState.projectFolderURL == nil ? .secondary : Color.accentColor)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("Project")
                .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
                    guard case let .success(url) = result else { return }
                    appState.projectFolderURL = url
                    appState.saveSettings()
                    rebuildViewModelPreservingMessages()
                }

                Spacer()

                if let vm = viewModel {
                    Text("\(vm.messages.count) msgs")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background {
            Rectangle()
                .fill(.bar)
                .overlay(alignment: .top) { Divider() }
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
        let newViewModel = appState.makeAgentViewModel(for: session)
        viewModel = newViewModel
        currentSessionID = session.id
        if !newViewModel.modelID.isEmpty {
            appState.modelName = newViewModel.modelID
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

private struct ChatToolsSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let viewModel: AgentViewModel

    var body: some View {
        NavigationStack {
            Form {
                Section("System Prompt") {
                    TextField("System prompt...", text: Binding(
                        get: { viewModel.systemPrompt },
                        set: { viewModel.systemPrompt = $0 }
                    ), axis: .vertical)
                        .lineLimit(3 ... 6)
                }

                Section("Parameters") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Temperature")
                            Spacer()
                            Text(String(format: "%.1f", viewModel.temperature))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: Binding(
                            get: { viewModel.temperature },
                            set: {
                                viewModel.temperature = $0
                                appState.temperature = $0
                                appState.saveSettings()
                            }
                        ), in: 0 ... 2, step: 0.1)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Max Tokens")
                            Spacer()
                            Text("\(viewModel.maxTokens)")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: Binding(
                            get: { Double(viewModel.maxTokens) },
                            set: {
                                let value = Int($0)
                                viewModel.maxTokens = value
                                appState.maxTokens = value
                                appState.saveSettings()
                            }
                        ), in: 512 ... 32768, step: 512)
                    }
                }
            }
            .navigationTitle("Chat Settings")
            .accessibilityIdentifier("chat.toolsSheet")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("chat.tools.done")
                }
            }
        }
    }
}
