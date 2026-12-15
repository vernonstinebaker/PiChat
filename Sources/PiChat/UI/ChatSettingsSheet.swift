import PiChat
import SwiftUI

@MainActor
struct ChatSettingsPopover: View {
    @Bindable var viewModel: AgentViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Configuration")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .center)

            Divider()
            systemPromptSection
            Divider()
            creativitySection
            responseBudgetSection
            compactionToggle
            contextWindowRow
        }
        .padding(16)
        .frame(width: 300)
    }

    private var systemPromptSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("System Prompt")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Optional system prompt…", text: $viewModel.systemPrompt, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3)
                .accessibilityIdentifier("chat.systemPrompt")
        }
    }

    private var creativitySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Creativity")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.1f", viewModel.temperature))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: $viewModel.temperature, in: 0 ... 2, step: 0.1)
                .accessibilityIdentifier("chat.temperature")
        }
    }

    private var responseBudgetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Response Budget")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(viewModel.maxTokens)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(
                value: Binding(
                    get: { Double(viewModel.maxTokens) },
                    set: { viewModel.maxTokens = Int($0.rounded()) }
                ),
                in: 512 ... 32768,
                step: 512
            )
            .accessibilityIdentifier("chat.maxTokens")
        }
    }

    private var compactionToggle: some View {
        Toggle("Compact long sessions", isOn: $viewModel.compactionEnabled)
            .font(.caption)
            .accessibilityIdentifier("chat.compactionEnabled")
    }

    private var contextWindowRow: some View {
        HStack {
            Text("Context Window")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(
                viewModel.learnedContextWindow == nil
                    ? "\(viewModel.effectiveContextWindow) tokens"
                    : "\(viewModel.effectiveContextWindow) tokens (server-reported)"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .accessibilityIdentifier("chat.contextWindow")
    }
}
