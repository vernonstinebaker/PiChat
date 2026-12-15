import PiChat
import SwiftUI

struct TimelineEntryRow: View {
    let entry: AgentTimelineEntry
    let shouldAutoExpand: Bool
    @State private var userOverride: ExpansionOverride = .none

    private enum ExpansionOverride {
        case none
        case expanded
        case collapsed
    }

    private var effectiveExpanded: Bool {
        switch userOverride {
        case .none: shouldAutoExpand
        case .expanded: true
        case .collapsed: false
        }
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
            runningToolRow(name)
        case .pendingAssistant:
            pendingAssistantRow
        case let .error(_, content):
            errorRow(content)
        case let .loop(_, level, tool, count):
            loopRow(level: level, tool: tool, count: count)
        }
    }

    private func runningToolRow(_ name: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
                .scaleEffect(0.7)
            Label(name, systemImage: "hammer")
                .font(.caption.weight(.medium))
            Spacer()
        }
        .foregroundStyle(.secondary)
        .padding(.vertical, 4)
    }

    private var pendingAssistantRow: some View {
        HStack(spacing: 8) {
            TypingIndicatorView()
            Text("Waiting for the model...")
                .font(.caption)
            Spacer()
        }
        .foregroundStyle(.secondary)
        .padding(.vertical, 4)
    }

    private func errorRow(_ content: String) -> some View {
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

    private func loopRow(level: String, tool: String, count: Int) -> some View {
        Text("loop \(level) \(tool) ×\(count)")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.vertical, 2)
    }

    private func assistantRow(content: String, reasoning: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Assistant", systemImage: "sparkles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)

            if let reasoning, !reasoning.isEmpty {
                reasoningSection(reasoning)
            }

            if !content.isEmpty {
                contentSection(content)
            }
        }
        .padding(.vertical, 4)
    }

    private func reasoningSection(_ reasoning: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            reasoningToggle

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
    }

    private var reasoningToggle: some View {
        Button(action: toggleExpanded) {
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
    }

    private func contentSection(_ content: String) -> some View {
        CopyableBubbleContent(copyText: content) {
            MarkdownView(content: content)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func expandableRow(label: String, systemImage: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            expandableToggle(label: label, systemImage: systemImage)

            if effectiveExpanded {
                expandableDetail(detail)
            }
        }
        .padding(.vertical, 4)
    }

    private func expandableToggle(label: String, systemImage: String) -> some View {
        Button(action: toggleExpanded) {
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
    }

    private func expandableDetail(_ detail: String) -> some View {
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

    private func toggleExpanded() {
        withAnimation(.spring(response: 0.3)) {
            userOverride = effectiveExpanded ? .collapsed : .expanded
        }
    }

    private func prettyPrinted(_ value: String) -> String {
        guard
            let data = value.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data),
            let pretty = try? JSONSerialization.data(
                withJSONObject: object,
                options: .prettyPrinted
            ) else
        {
            return value
        }
        return String(data: pretty, encoding: .utf8) ?? value
    }
}
