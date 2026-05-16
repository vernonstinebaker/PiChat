import PIChat
import SwiftUI

struct MessageBubble: View {
    let message: Message

    private struct AssistantDisplayContent {
        var reasoning: String?
        var response: String
        var extras: [MessageContent]
    }

    private var assistantDisplay: AssistantDisplayContent {
        var explicitReasoning = ""
        var response = ""
        var extras: [MessageContent] = []

        for block in message.content {
            switch block {
            case let .thinking(thinking):
                explicitReasoning += thinking.thinking
            case let .text(text):
                response += text.text
            case .toolCall:
                break // tool calls are shown in Trace only, not in the chat bubble
            default:
                extras.append(block)
            }
        }

        if explicitReasoning.isEmpty {
            let extracted = ThinkingContentExtractor.extract(from: response)
            if extracted.hasThinking {
                return AssistantDisplayContent(
                    reasoning: extracted.thinking,
                    response: extracted.mainContent.trimmingCharacters(in: .newlines),
                    extras: extras
                )
            }
        }

        return AssistantDisplayContent(
            reasoning: explicitReasoning.isEmpty ? nil : explicitReasoning,
            response: response.trimmingCharacters(in: .newlines),
            extras: extras
        )
    }

    var body: some View {
        HStack(alignment: .top) {
            if message.role == .user {
                Spacer(minLength: 60)
            }

            VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
                if message.role == .assistant {
                    let display = assistantDisplay

                    if let reasoning = display.reasoning {
                        ThinkingBubble(
                            content: reasoning,
                            copyText: reasoning,
                            collapsible: !display.response.isEmpty
                        )
                    }

                    if !display.response.isEmpty {
                        AssistantTextBubble(text: display.response)
                    }

                    ForEach(Array(display.extras.enumerated()), id: \.offset) { _, block in
                        contentBlockView(block)
                    }
                } else {
                    ForEach(Array(message.content.enumerated()), id: \.offset) { _, block in
                        contentBlockView(block)
                    }
                }
            }

            if message.role != .user {
                Spacer(minLength: 60)
            }
        }
    }

    @ViewBuilder
    private func contentBlockView(_ block: MessageContent) -> some View {
        switch block {
        case let .text(text):
            if message.role == .user {
                UserTextBubble(text: text.text.trimmingCharacters(in: .newlines))
            }
        case let .thinking(thinking):
            ThinkingBubble(
                content: thinking.thinking,
                copyText: thinking.thinking,
                collapsible: true
            )
        case .toolCall:
            EmptyView() // tool calls shown in Trace only
        case let .image(img):
            if
                let data = Data(base64Encoded: img.data),
                let nsImage = NSImage(data: data)
            {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

struct UserTextBubble: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline)
            .textSelection(.enabled)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.accentColor, in: .rect(cornerRadius: 16))
            .foregroundStyle(.white)
    }
}

struct AssistantTextBubble: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            CodeBlockView(content: text)
            CopyButton(text: text)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .foregroundStyle(.primary)
    }
}

private func jsonString(from dict: [String: JSONValue]) -> String {
    guard
        let data = try? JSONEncoder().encode(dict),
        let str = String(data: data, encoding: .utf8) else { return "{}" }
    return str
}
