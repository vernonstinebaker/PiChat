import PIChat
import SwiftUI

@MainActor
struct AgentChatView: View {
    @Environment(AppState.self) private var appState
    @State private var viewModel: AgentViewModel?
    @State private var inputText = ""
    @State private var showModelPicker = false
    @State private var toolsEnabled = false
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
            if viewModel == nil, let session = appState.selectedSession {
                viewModel = appState.makeAgentViewModel(for: session.viewModel.selectedModel)
            }
        }
        .onChange(of: appState.selectedSession?.id) { _, _ in
            if let session = appState.selectedSession {
                viewModel = appState.makeAgentViewModel(for: session.viewModel.selectedModel)
            }
        }
        .popover(isPresented: $showModelPicker) {
            ModelPickerView(
                modelName: Binding(
                    get: { appState.modelName },
                    set: { appState.modelName = $0
                        UserDefaults.standard.set($0, forKey: "lastSelectedModel")
                    }
                ),
                serverURL: appState.providerBaseURL,
                modelPreferences: appState.modelPreferences
            )
            .frame(width: 340, height: 440)
        }
    }

    private var modelSelectorBar: some View {
        Button { showModelPicker = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "cpu")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                Text(appState.modelName.isEmpty ? "Select Model" : shortModelName(appState.modelName))
                    .foregroundStyle(appState.modelName.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                Spacer()
                if let vm = viewModel, vm.isStreaming {
                    TypingIndicatorView()
                }
            }
            .contentShape(Rectangle())
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .background(appState.modelName.isEmpty ? Color.yellow.opacity(0.15) : Color.clear)
    }

    private var messagesArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    if let vm = viewModel {
                        if vm.messages.isEmpty {
                            emptyState
                        }
                        ForEach(vm.messages) { message in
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
        }
    }

    @ViewBuilder
    private var streamingIndicator: some View {
        if let vm = viewModel {
            if !vm.currentReasoning.isEmpty {
                LiveThinkingBubble(content: vm.currentReasoning)
            } else if !vm.currentResponse.isEmpty {
                Text(vm.currentResponse)
                    .font(.subheadline)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: .rect(cornerRadius: 16))
                    .foregroundStyle(.primary)
            } else if let toolName = vm.currentToolName {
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
        } else {
            guard canSend else { return }
            guard !appState.modelName.isEmpty else {
                showModelPicker = true
                return
            }
            let text = inputText
            inputText = ""
            if viewModel == nil {
                viewModel = appState.makeAgentViewModel(for: appState.modelName)
            }
            viewModel?.send(text)
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                appState.saveCurrentSession()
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
            }

            HStack {
                Button {
                    toolsEnabled.toggle()
                } label: {
                    Label("Tools", systemImage: toolsEnabled ? "hammer.fill" : "hammer")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            toolsEnabled ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.08),
                            in: Capsule()
                        )
                        .foregroundStyle(toolsEnabled ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)

                Button {
                    showFolderPicker = true
                } label: {
                    Label("Project", systemImage: "folder")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.08), in: Capsule())
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { _ in }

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
}
