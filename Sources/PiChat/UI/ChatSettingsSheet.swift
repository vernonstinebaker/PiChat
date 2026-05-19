import AppKit
import PIChat
import SwiftUI

// MARK: - Inspector Pane

enum InspectorPane: String, CaseIterable, Identifiable {
    case settings, parameters

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .settings: "Settings"
        case .parameters: "Parameters"
        }
    }
}

// MARK: - Chat Inspector

@MainActor
struct ChatSettingsSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openSettings) private var openSettings
    @Bindable var viewModel: AgentViewModel
    @Binding var selectedPane: InspectorPane
    let selectedModelName: String
    let onSelectModel: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Configuration")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .center)

                HStack {
                    Spacer()
                    Picker("Pane", selection: $selectedPane) {
                        ForEach(InspectorPane.allCases) { pane in
                            Text(pane.title).tag(pane)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                    Spacer()
                }

                switch selectedPane {
                case .settings: settingsPane
                case .parameters: parametersPane
                }
            }
            .padding(16)
        }
        .background(.bar)
        .inspectorColumnWidth(min: 260, ideal: 300, max: 360)
    }

    // MARK: - Settings Pane

    @ViewBuilder
    private var settingsPane: some View {
        Text("Session Settings Pane")
            .font(.system(size: 1))
            .foregroundStyle(.clear)

        InspectorCard(title: "Provider", subtitle: "Choose the provider for this session.") {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Session Provider")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Session Provider", selection: providerSelection) {
                        ForEach(appState.providerProfiles) { profile in
                            Text(profile.name).tag(profile.id)
                        }
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("chat.provider.session")
                }

                Button("Manage Providers…") {
                    openSettings()
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("chat.providers.manage")
            }
        }

        InspectorCard(title: "Model", subtitle: "Choose the model for this session.") {
            Button {
                onSelectModel()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "cpu")
                        .foregroundStyle(.secondary)
                    Text(selectedModelName.isEmpty ? "Select Model" : selectedModelName)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityIdentifier("chat.model.session")
        }
    }

    // MARK: - Parameters Pane

    @ViewBuilder
    private var parametersPane: some View {
        InspectorCard(title: "System Prompt", subtitle: "Instructions pinned to this chat.") {
            TextField("Optional system prompt…", text: $viewModel.systemPrompt, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(4 ... 10)
                .padding(10)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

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

    private var providerSelection: Binding<String> {
        Binding(
            get: {
                if !viewModel.providerProfileID.isEmpty {
                    return viewModel.providerProfileID
                }
                return appState.selectedProviderProfileID
            },
            set: { newValue in
                guard let session = appState.selectedSession else { return }
                appState.selectProviderProfile(newValue, for: session)
                viewModel.providerProfileID = newValue
            }
        )
    }
}

// MARK: - Inspector Card

private struct InspectorCard<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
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
