import PiChat
import SwiftUI

struct AgentChatComposer: View {
    @Environment(AppState.self) private var appState
    let viewModel: AgentViewModel?
    @Binding var inputText: String
    let selectedModelName: String
    let selectedEndpointHost: String?
    @Binding var conversationMode: AgentConversationMode
    @Binding var showFolderPicker: Bool
    let canSend: Bool
    let onSendOrStop: () -> Void
    let onReloadSession: () -> Void
    let onRebuildViewModel: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            if let errorMessage = viewModel?.lastError {
                ComposerErrorBanner(message: errorMessage) {
                    viewModel?.dismissError()
                }
            }
            composerContent
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .background {
            Rectangle()
                .fill(.bar)
                .overlay(alignment: .top) { Divider() }
        }
    }

    private var composerContent: some View {
        VStack(spacing: 10) {
            ComposerStatusRow(
                viewModel: viewModel,
                selectedModelName: selectedModelName,
                selectedEndpointHost: selectedEndpointHost
            )
            ComposerInputRow(
                inputText: $inputText,
                viewModel: viewModel,
                canSend: canSend,
                onSendOrStop: onSendOrStop
            )
            ComposerFooterRow(
                viewModel: viewModel,
                conversationMode: $conversationMode,
                showFolderPicker: $showFolderPicker,
                onReloadSession: onReloadSession,
                onRebuildViewModel: onRebuildViewModel
            )
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.secondary.opacity(0.06))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                }
        }
    }
}

struct ComposerErrorBanner: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 2) {
                Text("Request failed")
                    .font(.caption.weight(.semibold))
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("chat.errorBanner.dismiss")
        }
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.yellow.opacity(0.12))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.yellow.opacity(0.35), lineWidth: 1)
                }
        }
        .accessibilityIdentifier("chat.errorBanner")
    }
}

struct ComposerStatusRow: View {
    let viewModel: AgentViewModel?
    let selectedModelName: String
    let selectedEndpointHost: String?

    var body: some View {
        HStack(spacing: 10) {
            modelLabel
            if let endpoint = selectedEndpointHost {
                endpointLabel(endpoint)
            }
            if let vm = viewModel, vm.effectiveContextWindow > 0 {
                TokenUsageBadge(vm: vm)
            }
            Spacer(minLength: 12)
            trailingStatus
        }
        .font(.caption)
    }

    private var modelLabel: some View {
        Label(
            selectedModelName.isEmpty ? "No model selected" : shortModelName,
            systemImage: "cpu"
        )
        .foregroundStyle(selectedModelName.isEmpty ? .secondary : .primary)
    }

    private func endpointLabel(_ endpoint: String) -> some View {
        Text(endpoint)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    @ViewBuilder
    private var trailingStatus: some View {
        if viewModel?.isStreaming == true {
            // Long tool fan-outs otherwise look like a hang; name what's
            // running so the turn's activity is visible in the chat.
            let toolName = viewModel?.currentToolName
            Label(
                toolName.map { "Running \($0)…" } ?? "Generating",
                systemImage: "wrench.and.screwdriver"
            )
            .foregroundStyle(.secondary)
        } else {
            Label("Cmd-Return sends", systemImage: "command")
                .foregroundStyle(.secondary)
        }
    }

    private var shortModelName: String {
        selectedModelName.components(separatedBy: "/").last ?? selectedModelName
    }
}

struct TokenUsageBadge: View {
    let vm: AgentViewModel

    var body: some View {
        // Format: current sitting's context use / context window / complete
        // session total (includes everything compaction folded away).
        let usedTokens = vm.contextTokensUsed
        let window = vm.effectiveContextWindow
        let percent = Double(usedTokens) / Double(window)
        let color: Color = percent > 0.95 ? .red : (percent > 0.8 ? .orange : .secondary)
        let cacheHelp = cacheHelpText(for: vm.lastUsage)
        return Label(
            "\(formatTokenCount(usedTokens)) / \(formatTokenCount(window)) \(formatTokenCount(vm.sessionTokensTotal))",
            systemImage: "chart.bar.xaxis"
        )
        .foregroundStyle(color)
        .monospacedDigit()
        .accessibilityIdentifier("chat.tokenUsage")
        .help(cacheHelp)
        .accessibilityValue(cacheHelp)
        .overlay {
            Text(cacheHelp)
                .accessibilityIdentifier("chat.cachedTokens")
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(cacheHelp.isEmpty)
        }
    }

    private func cacheHelpText(for usage: ChatUsage?) -> String {
        guard let usage else { return "" }
        let percent = usage.promptTokens == 0
            ? 0
            : Int((Double(usage.cachedTokens) / Double(usage.promptTokens)) * 100)
        return "cached \(usage.cachedTokens) / prompt \(usage.promptTokens) (\(percent)%) · \(usage.toolSchemaCount) schemas"
    }

    private func formatTokenCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return "\(count / 1_000_000)M"
        } else if count >= 1000 {
            return "\(count / 1000)K"
        }
        return "\(count)"
    }
}

struct ComposerInputRow: View {
    @Binding var inputText: String
    let viewModel: AgentViewModel?
    let canSend: Bool
    let onSendOrStop: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Send a message to the model…", text: $inputText, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1 ... 6)
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .onSubmit { onSendOrStop() }
                .accessibilityIdentifier("chat.input")

            SendButton(
                isStreaming: viewModel?.isStreaming == true,
                canSend: canSend,
                action: onSendOrStop
            )
        }
    }
}

struct SendButton: View {
    let isStreaming: Bool
    let canSend: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isStreaming ? "stop.fill" : "arrow.up")
                .font(.body.bold())
                .frame(width: 38, height: 38)
                .background(backgroundShape, in: Circle())
                .foregroundStyle(foregroundStyle)
        }
        .disabled(!canSend && !isStreaming)
        .buttonStyle(.plain)
        .keyboardShortcut(.return, modifiers: [.command])
        .accessibilityIdentifier("chat.send")
    }

    private var backgroundShape: Color {
        if isStreaming {
            return Color.red
        }
        return canSend ? Color.accentColor : Color.secondary.opacity(0.15)
    }

    private var foregroundStyle: Color {
        isStreaming || canSend ? .white : .secondary
    }
}
