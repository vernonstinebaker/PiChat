import PIChat
import SwiftUI

struct AgentTraceView: View {
    let messages: [ChatMessage]
    let streamingToolCalls: [ToolCall]
    let streamingToolResults: [String: String]

    var body: some View {
        List {
            ForEach(messages) { message in
                if message.role == "tool" {
                    ToolMessageRow(message: message)
                } else if let toolCalls = message.toolCalls, !toolCalls.isEmpty {
                    ForEach(toolCalls, id: \.id) { call in
                        ToolCallRow(toolCall: call)
                    }
                } else if message.role == "assistant" {
                    AssistantTraceRow(message: message)
                }
            }
        }
        .listStyle(.plain)
    }
}

private struct ToolCallRow: View {
    let toolCall: ToolCall
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.spring(response: 0.3)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "hammer")
                        .font(.caption)
                    Text(toolCall.name)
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
                Text(toolCall.argumentsJSON)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ultraThinMaterial, in: .rect(cornerRadius: 6))
            }
        }
        .padding(.vertical, 4)
    }
}

private struct ToolMessageRow: View {
    let message: ChatMessage
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.spring(response: 0.3)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.merge")
                        .font(.caption)
                    Text(message.toolName ?? "tool")
                        .font(.caption.weight(.medium))
                    Text("result")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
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
                Text(message.content)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ultraThinMaterial, in: .rect(cornerRadius: 6))
            }
        }
        .padding(.vertical, 4)
    }
}

private struct AssistantTraceRow: View {
    let message: ChatMessage

    var body: some View {
        Text(message.content)
            .font(.caption)
            .foregroundStyle(.primary)
            .textSelection(.enabled)
            .padding(.vertical, 4)
    }
}
