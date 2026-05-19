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
    @Bindable var viewModel: AgentViewModel
    @Binding var selectedPane: InspectorPane

    // Settings pane local state
    @State private var requestTimeout = 120.0
    @State private var colorScheme = "system"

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
        .onAppear { loadSettings() }
        .onDisappear { applySettings() }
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
                            VStack(alignment: .leading) {
                                Text(profile.name).tag(profile.id)
                            }
                        }
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("chat.provider.session")
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Request Timeout")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(requestTimeout))s")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $requestTimeout, in: 10 ... 600, step: 10)
                }
            }
        }

        InspectorCard(title: "Appearance", subtitle: "App color scheme.") {
            Picker("Color Scheme", selection: $colorScheme) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .onChange(of: colorScheme) { _, new in
                UserDefaults.standard.set(new, forKey: "colorScheme")
                applyColorScheme(new)
            }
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

    // MARK: - Helpers

    private func loadSettings() {
        requestTimeout = appState.requestTimeout
        colorScheme = UserDefaults.standard.string(forKey: "colorScheme") ?? "system"
    }

    private func applySettings() {
        appState.requestTimeout = requestTimeout
        appState.saveSettings()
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

// MARK: - Color Scheme

@MainActor
private func applyColorScheme(_ scheme: String) {
    switch scheme {
    case "light": NSApp.appearance = NSAppearance(named: .aqua)
    case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
    default: NSApp.appearance = nil
    }
}
