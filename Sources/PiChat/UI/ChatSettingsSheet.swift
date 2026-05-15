import PIChat
import SwiftUI

@MainActor
struct ChatSettingsSheet: View {
    @Bindable var viewModel: AgentViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Configuration")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .center)

                systemPromptCard

                samplingCard
            }
            .padding(16)
        }
        .background(.bar)
        .inspectorColumnWidth(min: 240, ideal: 280, max: 340)
    }

    // MARK: - Cards

    private var systemPromptCard: some View {
        InspectorCard(title: "System Prompt", subtitle: "Instructions pinned to this chat.") {
            TextField("Optional system prompt…", text: $viewModel.systemPrompt, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(4 ... 10)
                .padding(10)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var samplingCard: some View {
        InspectorCard(title: "Sampling", subtitle: "Tune creativity and response budget.") {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Response creativity")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%.1f", viewModel.temperature))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $viewModel.temperature, in: 0 ... 2, step: 0.1)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Response budget")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(viewModel.maxTokens)")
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
                }
            }
        }
    }
}

// MARK: - Inspector Card

private struct InspectorCard<Content: View>: View {
    let title: String
    let subtitle: String
    let content: Content

    init(title: String, subtitle: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.06))
        }
    }
}
