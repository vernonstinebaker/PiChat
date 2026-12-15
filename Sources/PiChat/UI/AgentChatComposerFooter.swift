import PiChat
import SwiftUI

struct ComposerFooterRow: View {
    @Environment(AppState.self) private var appState
    let viewModel: AgentViewModel?
    @Binding var conversationMode: AgentConversationMode
    @Binding var showFolderPicker: Bool
    let onReloadSession: () -> Void
    let onRebuildViewModel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ProjectMenuButton(
                showFolderPicker: $showFolderPicker,
                onReloadSession: onReloadSession,
                onRebuildViewModel: onRebuildViewModel
            )

            if appState.projectFolderURL != nil {
                ClearProjectButton(
                    onReloadSession: onReloadSession,
                    onRebuildViewModel: onRebuildViewModel
                )
            }

            ConversationModeButton(mode: $conversationMode)

            Spacer()

            if let vm = viewModel {
                MessageCountLabel(count: vm.messages.count)
            }
        }
    }
}

struct ProjectMenuButton: View {
    @Environment(AppState.self) private var appState
    @Binding var showFolderPicker: Bool
    let onReloadSession: () -> Void
    let onRebuildViewModel: () -> Void

    var body: some View {
        Menu {
            Button {
                showFolderPicker = true
            } label: {
                Label("Choose Project Folder…", systemImage: "folder.badge.plus")
            }

            TrustToggle(onReloadSession: onReloadSession)
        } label: {
            ProjectLabel()
        }
        .menuStyle(.borderlessButton)
        .accessibilityIdentifier("Project")
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
            handleFolderResult(result)
        }
    }

    private func handleFolderResult(_ result: Result<URL, Error>) {
        guard case let .success(url) = result else { return }
        appState.projectFolderURL = url
        appState.reloadSubAgentDefinitions()
        appState.saveSettings()
        onRebuildViewModel()
    }
}

struct TrustToggle: View {
    @Environment(AppState.self) private var appState
    let onReloadSession: () -> Void

    var body: some View {
        Toggle(
            isOn: Binding(
                get: { appState.isProjectTrusted },
                set: { trusted in
                    appState.setProjectTrust(trusted)
                    onReloadSession()
                }
            )
        ) {
            Label("Trust AGENTS.md", systemImage: "lock")
        }
        .disabled(appState.projectFolderURL == nil)
    }
}

struct ProjectLabel: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Label(projectLabel, systemImage: projectIcon)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                appState.projectFolderURL == nil
                    ? Color.secondary.opacity(0.08)
                    : Color.accentColor.opacity(0.14),
                in: Capsule()
            )
            .foregroundStyle(appState.projectFolderURL == nil ? .secondary : Color.accentColor)
            .lineLimit(1)
    }

    private var projectLabel: String {
        appState.projectFolderURL?.lastPathComponent ?? "Project"
    }

    private var projectIcon: String {
        guard appState.projectFolderURL != nil else { return "folder.badge.plus" }
        return appState.isProjectTrusted ? "folder" : "folder.badge.questionmark"
    }
}

struct ClearProjectButton: View {
    @Environment(AppState.self) private var appState
    let onReloadSession: () -> Void
    let onRebuildViewModel: () -> Void

    var body: some View {
        Button {
            appState.projectFolderURL = nil
            appState.reloadSubAgentDefinitions()
            appState.saveSettings()
            onRebuildViewModel()
        } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .buttonStyle(.plain)
        .help("Clear attached project")
    }
}

struct ConversationModeButton: View {
    @Binding var mode: AgentConversationMode

    var body: some View {
        Button {
            mode = mode == .agent ? .chat : .agent
        } label: {
            Label(mode.title, systemImage: mode == .agent ? "sparkles" : "bubble.left")
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    mode == .agent
                        ? Color.accentColor.opacity(0.14)
                        : Color.secondary.opacity(0.08),
                    in: Capsule()
                )
                .foregroundStyle(mode == .agent ? Color.accentColor : Color.secondary)
                .lineLimit(1)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chat.viewMode")
    }
}

struct MessageCountLabel: View {
    let count: Int

    var body: some View {
        Text("\(count) msgs")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .monospacedDigit()
            .accessibilityIdentifier("chat.messageCount")
    }
}
