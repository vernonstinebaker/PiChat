import PiChat
import SwiftUI

struct AgentChatHeader: View {
    let selectedModelName: String
    let selectedProviderProfile: ProviderProfile?
    let viewModel: AgentViewModel?
    @Binding var showModelPicker: Bool
    @Binding var showChatSettings: Bool
    let onModelSelected: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ModelSelectorButton(
                selectedModelName: selectedModelName,
                selectedProviderName: selectedProviderProfile?.name ?? "",
                isStreaming: viewModel?.isStreaming == true,
                isDisabled: viewModel?.isStreaming == true,
                onTap: { showModelPicker = true }
            )
            ChatSettingsButton(viewModel: viewModel, showChatSettings: $showChatSettings)
        }
        .padding(.horizontal, 12)
        .background(.bar)
    }
}

struct ModelSelectorButton: View {
    let selectedModelName: String
    let selectedProviderName: String
    let isStreaming: Bool
    let isDisabled: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            ModelSelectorLabel(
                selectedModelName: selectedModelName,
                selectedProviderName: selectedProviderName,
                isStreaming: isStreaming
            )
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .disabled(isDisabled)
        .accessibilityIdentifier("Model Selector")
    }
}

struct ModelSelectorLabel: View {
    let selectedModelName: String
    let selectedProviderName: String
    let isStreaming: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "cpu")
                .foregroundStyle(.secondary)
                .font(.caption)

            if selectedModelName.isEmpty {
                Text("Select Model")
                    .foregroundStyle(.secondary)
            } else {
                ModelSelectorTitle(
                    providerName: selectedProviderName,
                    modelName: displayModelName
                )
            }

            Spacer()

            if isStreaming {
                TypingIndicatorView()
            }

            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
    }

    private var displayModelName: String {
        selectedModelName.components(separatedBy: "/").last ?? selectedModelName
    }
}

struct ModelSelectorTitle: View {
    let providerName: String
    let modelName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(providerName)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(modelName)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }
}

struct ChatSettingsButton: View {
    let viewModel: AgentViewModel?
    @Binding var showChatSettings: Bool

    var body: some View {
        Button {
            showChatSettings.toggle()
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.body)
                .frame(width: 32, height: 32)
                .background(
                    showChatSettings
                        ? Color.accentColor.opacity(0.15)
                        : Color.secondary.opacity(0.12),
                    in: Circle()
                )
        }
        .buttonStyle(.plain)
        .disabled(viewModel == nil)
        .accessibilityIdentifier("chat.settings")
        .accessibilityLabel("Session Settings")
        .popover(isPresented: $showChatSettings, arrowEdge: .top) {
            if let viewModel {
                ChatSettingsPopover(viewModel: viewModel)
            }
        }
    }
}

struct AgentChatModelPicker: View {
    @Environment(AppState.self) private var appState
    let selectedModelName: String
    let selectedProviderProfile: ProviderProfile?
    let onModelSelected: () -> Void

    var body: some View {
        let providerID = selectedProviderProfile?.id
            ?? appState.providerService.providerProfiles.first?.id
            ?? ""
        return ModelPickerView(
            modelName: selectedModelName,
            providerProfiles: appState.providerService.providerProfiles,
            authTokenProvider: { appState.cachedAuthToken(for: $0) },
            modelPreferences: appState.modelPreferences,
            currentProviderID: providerID,
            onModelSelected: { modelID, providerID in
                appState.selectModel(modelID, providerID: providerID)
                onModelSelected()
            },
            cachedCatalogs: appState.cachedModelCatalogs,
            onCatalogsUpdated: { appState.cachedModelCatalogs = $0 }
        )
        .frame(width: 340, height: 440)
    }
}
