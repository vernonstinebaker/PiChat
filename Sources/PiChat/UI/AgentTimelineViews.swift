import PiChat
import SwiftUI

struct TimelineRunView: View {
    let run: AgentTimelineRun
    let isMostRecentRun: Bool
    @State private var isExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let prompt = run.prompt {
                TimelinePromptView(
                    prompt: prompt,
                    eventCount: run.entries.count,
                    isExpanded: isExpanded,
                    onToggle: toggleExpanded
                )
            } else if !run.entries.isEmpty {
                Button(action: toggleExpanded) {
                    HStack(spacing: 10) {
                        Label("Run", systemImage: "text.bubble")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        Spacer()

                        Text(eventLabel)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)

                        Image(systemName: "chevron.down")
                            .font(.caption2.bold())
                            .rotationEffect(.degrees(isExpanded ? 0 : -90))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(14)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("timeline.run.toggle")
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 0) {
                    if !run.entries.isEmpty {
                        if run.prompt != nil {
                            Divider()
                                .overlay {
                                    Color.white.opacity(0.12)
                                }
                        }

                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(run.entries.enumerated()), id: \.element.id) { idx, entry in
                                TimelineEntryRow(
                                    entry: entry,
                                    shouldAutoExpand: isMostRecentRun && idx == run.entries.indices.last
                                )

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

    private var eventLabel: String {
        "\(run.entries.count) event\(run.entries.count == 1 ? "" : "s")"
    }

    private func toggleExpanded() {
        withAnimation(.spring(response: 0.3)) {
            isExpanded.toggle()
        }
    }
}

private struct TimelinePromptView: View {
    let prompt: Message
    let eventCount: Int
    let isExpanded: Bool
    let onToggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("Prompt", systemImage: "person.crop.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()

                if eventCount > 0 {
                    Button(action: onToggle) {
                        HStack(spacing: 8) {
                            Text("\(eventCount) event\(eventCount == 1 ? "" : "s")")
                                .font(.caption2)
                            Image(systemName: "chevron.down")
                                .font(.caption2.bold())
                                .rotationEffect(.degrees(isExpanded ? 0 : -90))
                        }
                        .foregroundStyle(.tertiary)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("timeline.run.toggle")
                }
            }

            Text(promptText)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(.rect)
        .onTapGesture(perform: onToggle)
        .accessibilityIdentifier("timeline.run.prompt")
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            Color.accentColor.opacity(0.06)
        }
    }

    private var promptText: String {
        prompt.content.compactMap {
            if case let .text(content) = $0 {
                content.text
            } else {
                nil
            }
        }.joined()
    }
}

private struct TimelineEntryRow: View {
    let entry: AgentTimelineEntry
    let shouldAutoExpand: Bool
    @State private var userOverride: Bool?

    private var effectiveExpanded: Bool {
        userOverride ?? shouldAutoExpand
    }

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
        case let .loop(_, level, tool, count):
            Text("loop \(level) \(tool) ×\(count)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 2)
        }
    }

    private func assistantRow(content: String, reasoning: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Assistant", systemImage: "sparkles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)

            if let reasoning, !reasoning.isEmpty {
                Button {
                    withAnimation(.spring(response: 0.3)) {
                        userOverride = !effectiveExpanded
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "brain")
                            .font(.caption)
                        Text("Thinking")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.caption2.bold())
                            .rotationEffect(.degrees(effectiveExpanded ? 0 : -90))
                    }
                    .foregroundStyle(.secondary)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)

                if effectiveExpanded {
                    CopyableBubbleContent(copyText: reasoning) {
                        Text(reasoning)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            if !content.isEmpty {
                CopyableBubbleContent(copyText: content) {
                    MarkdownView(content: content)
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
                withAnimation(.spring(response: 0.3)) {
                    userOverride = !effectiveExpanded
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: systemImage)
                        .font(.caption)
                    Text(label)
                        .font(.caption.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption2.bold())
                        .rotationEffect(.degrees(effectiveExpanded ? 0 : -90))
                }
                .foregroundStyle(.secondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if effectiveExpanded {
                CopyableBubbleContent(copyText: detail) {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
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
        return String(data: pretty, encoding: .utf8) ?? value
    }
}
