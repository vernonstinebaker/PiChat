import PIChat
import SwiftUI

struct MessageBubble: View {
    let message: Message

    var body: some View {
        HStack(alignment: .top) {
            if message.role == .user {
                Spacer(minLength: 60)
            }

            VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
                ForEach(Array(message.content.enumerated()), id: \.offset) { _, block in
                    contentBlockView(block)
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
                UserTextBubble(text: text.text)
            } else {
                AssistantTextBubble(text: text.text)
            }
        case let .thinking(thinking):
            ThinkingBubble(
                content: thinking.thinking,
                copyText: thinking.thinking,
                collapsible: true
            )
        case let .toolCall(tc):
            ToolCallChip(call: ToolCall(id: tc.id, name: tc.name, argumentsJSON: jsonString(from: tc.arguments)))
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
