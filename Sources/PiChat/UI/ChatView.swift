import PIChat
import SwiftUI

@MainActor
struct ChatView: View {
    @Environment(AppState.self) private var appState
    @Bindable var viewModel: ChatViewModel
    @State private var showModelPicker = false
    @State private var toolsEnabled = false
    @State private var showFolderPicker = false
    @State private var showImagePicker = false
    @State private var selectedImages: [ImageAttachment] = []

    var body: some View {
        VStack(spacing: 0) {
            modelSelectorBar
            Divider()
            messagesArea
            Divider()
            inputArea
        }
        .popover(isPresented: $showModelPicker) {
            ModelPickerView(
                modelName: $viewModel.selectedModel,
                serverURL: appState.providerBaseURL,
                modelPreferences: appState.modelPreferences
            )
            .frame(width: 340, height: 440)
        }
        .onChange(of: viewModel.selectedModel) { _, new in
            if !new.isEmpty {
                UserDefaults.standard.set(new, forKey: "lastSelectedModel")
            }
        }
    }

    private var modelSelectorBar: some View {
        Button { showModelPicker = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "cpu")
                    .foregroundStyle(.secondary)
                    .font(.caption)

                Text(viewModel.selectedModel.isEmpty
                    ? "Select Model"
                    : shortModelName(viewModel.selectedModel))
                    .foregroundStyle(viewModel.selectedModel.isEmpty ? .secondary : .primary)
                    .lineLimit(1)

                Spacer()

                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if viewModel.isStreaming {
                    TypingIndicatorView()
                }
            }
            .contentShape(Rectangle())
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .background(viewModel.selectedModel.isEmpty
            ? Color.yellow.opacity(0.15)
            : Color.clear
        )
    }

    private func shortModelName(_ id: String) -> String {
        id.components(separatedBy: "/").last ?? id
    }

    private var messagesArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    if viewModel.messages.isEmpty, viewModel.streamingContent.isEmpty {
                        emptyState
                    }

                    ForEach(viewModel.messages) { message in
                        if message.role == "tool" {
                            ToolExecutionBubble(
                                toolName: message.toolName ?? "tool",
                                result: message.content
                            )
                            .id(message.id)
                        } else {
                            FinalMessageBubble(message: message)
                                .id(message.id)
                        }
                    }

                    if viewModel.isStreaming {
                        streamingContent
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 24)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: viewModel.messages.count) { _, _ in
                scrollToLast(proxy: proxy)
            }
            .onChange(of: viewModel.streamingContent) { _, _ in
                withAnimation { proxy.scrollTo("streaming", anchor: .bottom) }
            }
            .onChange(of: viewModel.streamingToolCalls.count) { _, _ in
                withAnimation { proxy.scrollTo("streaming", anchor: .bottom) }
            }
            .onChange(of: viewModel.lastError) { _, _ in
                scrollToLast(proxy: proxy)
            }
        }
    }

    @ViewBuilder
    private var streamingContent: some View {
        if
            viewModel.streamState.isUsingStructuredReasoning,
            viewModel.streamState.hasReasoning || !viewModel.streamState.content.isEmpty
        {
            let isInverted = viewModel.streamState.content.isEmpty
                && !viewModel.streamState.rawMergedContent.isEmpty
            LiveStructuredBubble(
                reasoning: isInverted
                    ? viewModel.streamState.rawMergedContent
                    : viewModel.streamState.reasoning,
                content: isInverted
                    ? viewModel.streamState.reasoning
                    : viewModel.streamState.content
            )
            .id("streaming")
        } else if viewModel.hasCompatibilityThinking {
            LiveStructuredBubble(
                reasoning: viewModel.compatibilityThinking,
                content: viewModel.compatibilityResponse
            )
            .id("streaming")
        } else if !viewModel.streamingToolCalls.isEmpty {
            LiveToolCallBubble(toolCalls: viewModel.streamingToolCalls)
                .id("streaming")
        } else if !viewModel.streamingContent.isEmpty {
            StreamingBubble(content: viewModel.streamingContent)
                .id("streaming")
        }
    }

    private func scrollToLast(proxy: ScrollViewProxy) {
        if let last = viewModel.messages.last {
            let anchor: UnitPoint = shouldAnchorToTop(last) ? .top : .bottom
            withAnimation { proxy.scrollTo(last.id, anchor: anchor) }
        }
    }

    private func shouldAnchorToTop(_ message: ChatMessage) -> Bool {
        guard message.role == "assistant" else { return false }
        if let reasoning = message.reasoningContent, !reasoning.isEmpty { return true }
        return ThinkingContentExtractor.extract(from: message.content).hasThinking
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
        !viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !viewModel.isStreaming
    }

    private func sendOrStop() {
        if viewModel.isStreaming {
            viewModel.stop()
        } else {
            guard canSend else { return }
            guard !viewModel.selectedModel.isEmpty else {
                showModelPicker = true
                return
            }
            if !selectedImages.isEmpty {
                viewModel.sendWithImages(provider: appState.makeProvider(), images: selectedImages)
                selectedImages = []
            } else if toolsEnabled {
                viewModel.sendAgent(
                    provider: appState.makeProvider(),
                    tools: appState.makeAgentService(for: viewModel.selectedModel).toolRegistry
                )
            } else {
                viewModel.send(provider: appState.makeProvider())
            }
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                appState.saveCurrentSession()
            }
        }
    }

    private var inputArea: some View {
        VStack(spacing: 8) {
            if !selectedImages.isEmpty {
                HStack {
                    ForEach(selectedImages.indices, id: \.self) { idx in
                        if let nsImage = NSImage(data: selectedImages[idx].data) {
                            Image(nsImage: nsImage)
                                .resizable()
                                .scaledToFit()
                                .frame(height: 60)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(alignment: .topTrailing) {
                                    Button {
                                        selectedImages.remove(at: idx)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.white)
                                            .background(Circle().fill(.black.opacity(0.5)))
                                    }
                                    .buttonStyle(.plain)
                                    .padding(4)
                                }
                        }
                    }
                }
                .padding(.horizontal, 4)
            }

            if let error = viewModel.lastError, !error.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.caption)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        viewModel.lastError = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(alignment: .bottom, spacing: 8) {
                TextField("Send a message…", text: $viewModel.inputText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1 ... 8)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .onSubmit { sendOrStop() }

                Button {
                    sendOrStop()
                } label: {
                    Image(systemName: viewModel.isStreaming ? "stop.fill" : "arrow.up")
                        .font(.body.bold())
                        .frame(width: 28, height: 28)
                        .background(
                            viewModel.isStreaming
                                ? Color.red
                                : (canSend ? Color.accentColor : Color.secondary.opacity(0.15)),
                            in: Circle()
                        )
                        .foregroundStyle(viewModel.isStreaming ? .white : (canSend ? .white : .secondary))
                }
                .buttonStyle(.plain)
                .disabled(!canSend && !viewModel.isStreaming)
                .keyboardShortcut(.return, modifiers: [.command])
            }
            .onDrop(of: [.image], isTargeted: nil) { providers in
                for provider in providers {
                    provider.loadDataRepresentation(forTypeIdentifier: "public.image") { data, _ in
                        guard let data else { return }
                        let attachment = ImageAttachment(data: data, format: "png")
                        DispatchQueue.main.async {
                            selectedImages.append(attachment)
                        }
                    }
                }
                return true
            }

            HStack {
                Button {
                    showImagePicker = true
                } label: {
                    Label("Photo", systemImage: !selectedImages.isEmpty ? "photo.fill" : "photo")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            !selectedImages.isEmpty
                                ? Color.accentColor.opacity(0.16)
                                : Color.secondary.opacity(0.08),
                            in: Capsule()
                        )
                        .foregroundStyle(!selectedImages.isEmpty ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .help("Attach image")
                .fileImporter(isPresented: $showImagePicker, allowedContentTypes: [.image]) { result in
                    if
                        case let .success(url) = result,
                        let data = try? Data(contentsOf: url)
                    {
                        let ext = url.pathExtension.lowercased()
                        selectedImages.append(ImageAttachment(data: data, format: ext))
                    }
                }

                Button {
                    toolsEnabled.toggle()
                } label: {
                    Label("Tools", systemImage: toolsEnabled ? "hammer.fill" : "hammer")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            toolsEnabled
                                ? Color.accentColor.opacity(0.16)
                                : Color.secondary.opacity(0.08),
                            in: Capsule()
                        )
                        .foregroundStyle(toolsEnabled ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .help("Enable tool calling")

                Button {
                    showFolderPicker = true
                } label: {
                    Label("Project", systemImage: viewModel.projectPath != nil ? "folder.fill" : "folder")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            viewModel.projectPath != nil
                                ? Color.accentColor.opacity(0.16)
                                : Color.secondary.opacity(0.08),
                            in: Capsule()
                        )
                        .foregroundStyle(viewModel.projectPath != nil ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .help(viewModel.projectPath ?? "Select project folder")
                .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
                    if case let .success(url) = result {
                        viewModel.projectPath = url.path
                    }
                }

                Button {
                    viewModel.includeReasoning.toggle()
                } label: {
                    Label("Think", systemImage: "lightbulb")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            viewModel.includeReasoning
                                ? Color.accentColor.opacity(0.16)
                                : Color.secondary.opacity(0.08),
                            in: Capsule()
                        )
                        .foregroundStyle(viewModel.includeReasoning ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)

                Spacer()

                if viewModel.needsCompaction {
                    Button {
                        viewModel.compact()
                    } label: {
                        Text("Compact")
                            .font(.caption2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.orange)
                }

                HStack(spacing: 2) {
                    Text("\(viewModel.estimatedTokens)")
                        .foregroundColor(viewModel.needsCompaction ? .orange : .secondary)
                    Text("/")
                        .foregroundStyle(.secondary)
                    Text("\(viewModel.maxTokens)")
                        .foregroundStyle(.secondary)
                }
                .font(.caption2)
                .monospacedDigit()

                if viewModel.tokenPrompt + viewModel.tokenCompletion > 0 {
                    Text("last: \(viewModel.tokenPrompt + viewModel.tokenCompletion) tok")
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
}
