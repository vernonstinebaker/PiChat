import PIChat
import SwiftUI

struct ChatView: View {
    @Environment(AppState.self) private var appState
    @State private var inputText = ""
    @State private var isStreaming = false
    @State private var streamingContent = ""

    var body: some View {
        VStack(spacing: 0) {
            if let session = appState.selectedSession {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(session.messages) { message in
                                MessageBubble(message: message)
                            }

                            if isStreaming {
                                MessageBubble(
                                    message: ChatMessage(role: "assistant", content: streamingContent)
                                )
                                .id("streaming")
                            }
                        }
                        .padding()
                    }
                    .onChange(of: session.messages.count) { _, _ in
                        if let last = session.messages.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                    .onChange(of: streamingContent) { _, _ in
                        proxy.scrollTo("streaming", anchor: .bottom)
                    }
                }
            } else {
                ContentUnavailableView("No Session", systemImage: "bubble.left.and.bubble.right")
            }

            Divider()

            HStack(alignment: .bottom, spacing: 8) {
                TextField("Message", text: $inputText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1 ... 10)
                    .padding(8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))

                Button(action: sendMessage) {
                    Image(systemName: isStreaming ? "stop.fill" : "arrow.up.circle.fill")
                        .font(.title2)
                }
                .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isStreaming)
                .keyboardShortcut(.return, modifiers: [])
            }
            .padding()
        }
    }

    private func sendMessage() {
        guard !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let text = inputText
        inputText = ""
        isStreaming = true
        streamingContent = ""

        Task {
            defer { isStreaming = false }

            guard let session = appState.selectedSession else { return }
            session.appendUserMessage(text)

            let request = ChatCompletionRequest(
                model: appState.modelName,
                messages: session.messages,
                maxTokens: appState.maxTokens,
                temperature: appState.temperature
            )

            var fullContent = ""
            do {
                for try await chunk in appState.makeProvider().stream(request) {
                    if let content = chunk.deltaContent {
                        fullContent += content
                        streamingContent = fullContent
                    }
                }
                streamingContent = ""
                session.appendAssistantMessage(fullContent)
            } catch {
                streamingContent = ""
                session.appendAssistantMessage("Error: \(error.localizedDescription)")
            }
        }
    }
}

struct MessageBubble: View {
    let message: ChatMessage

    var body: some View {
        HStack {
            if message.role == "user" { Spacer(minLength: 60) }

            VStack(alignment: message.role == "user" ? .trailing : .leading, spacing: 4) {
                if let reasoning = message.reasoningContent, !reasoning.isEmpty {
                    Text(reasoning)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(8)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                }

                if !message.content.isEmpty {
                    Text(message.content)
                        .padding(10)
                        .background(
                            message.role == "user"
                                ? Color.accentColor
                                : Color(.controlBackgroundColor)
                        )
                        .foregroundStyle(message.role == "user" ? .white : .primary)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                if let toolCalls = message.toolCalls, !toolCalls.isEmpty {
                    ForEach(toolCalls, id: \.id) { call in
                        HStack(spacing: 4) {
                            Image(systemName: "hammer")
                            Text(call.name)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(6)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }

            if message.role == "assistant" { Spacer(minLength: 60) }
        }
    }
}
