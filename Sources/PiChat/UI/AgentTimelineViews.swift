import PiChat
import SwiftUI

struct TimelineRunView: View {
    let run: AgentTimelineRun
    let isMostRecentRun: Bool
    @State private var isExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isExpanded {
                expandedBody
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.06))
        }
    }

    @ViewBuilder
    private var header: some View {
        if let prompt = run.prompt {
            TimelinePromptView(
                prompt: prompt,
                eventCount: run.entries.count,
                isExpanded: isExpanded,
                onToggle: toggleExpanded
            )
        } else if !run.entries.isEmpty {
            runToggleButton
        }
    }

    private var runToggleButton: some View {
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

    @ViewBuilder
    private var expandedBody: some View {
        if !run.entries.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if run.prompt != nil {
                    Divider()
                        .overlay {
                            Color.white.opacity(0.12)
                        }
                }
                entries
            }
        }
    }

    private var entries: some View {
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
                    toggleButton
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

    private var toggleButton: some View {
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
