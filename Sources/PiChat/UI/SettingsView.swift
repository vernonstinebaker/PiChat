import PIChat
import SwiftUI
#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

private enum SettingsPane: String, CaseIterable, Identifiable {
    case providers = "Providers"
    case general = "General"

    var id: Self {
        self
    }

    var icon: String {
        switch self {
        case .providers:
            "network"
        case .general:
            "gearshape"
        }
    }

    var description: String {
        switch self {
        case .providers:
            "Manage provider connections, credentials, and defaults for new chats."
        case .general:
            "Appearance and request behavior that apply across the app."
        }
    }
}

private struct ProviderEditorState: Identifiable {
    let profile: ProviderProfile?
    let authToken: String

    var id: String {
        profile?.id ?? "new-provider"
    }
}

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss // periphery:ignore

    @State private var selectedPane: SettingsPane = .providers
    @State private var requestTimeout: Double = 60.0
    @State private var colorScheme: String = "system"
    @State private var providerEditor: ProviderEditorState?

    var body: some View {
        #if os(macOS)
            NavigationSplitView {
                settingsSidebar
            } detail: {
                paneContent(for: selectedPane)
            }
            .navigationSplitViewStyle(.balanced)
            .frame(minWidth: 880, minHeight: 560)
            .accessibilityIdentifier("settings.root")
            .sheet(item: $providerEditor) { editor in
                ProviderEditorSheet(editing: editor.profile, initialAuthToken: editor.authToken)
                    .environment(appState)
            }
            .onAppear { loadFromAppState() }
            .onDisappear { applySettings() }
        #else
            NavigationStack {
                List {
                    ForEach(SettingsPane.allCases) { pane in
                        NavigationLink(value: pane) {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(pane.rawValue, systemImage: pane.icon)
                                Text(pane.description)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: SettingsPane.self) { pane in
                    paneContent(for: pane)
                        .navigationTitle(pane.rawValue)
                        .navigationBarTitleDisplayMode(.inline)
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            applySettings()
                            dismiss()
                        }
                    }
                }
            }
            .accessibilityIdentifier("settings.root")
            .sheet(item: $providerEditor) { editor in
                ProviderEditorSheet(editing: editor.profile, initialAuthToken: editor.authToken)
                    .environment(appState)
            }
            .onAppear { loadFromAppState() }
        #endif
    }

    private var settingsSidebar: some View {
        List {
            ForEach(SettingsPane.allCases) { pane in
                let isSelected = selectedPane == pane
                Button {
                    selectedPane = pane
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: pane.icon)
                            .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                            .frame(width: 18)
                        Text(pane.rawValue)
                        Spacer()
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
                .accessibilityIdentifier("settings.nav.\(pane.rawValue.lowercased())")
            }
        }
        .listStyle(.sidebar)
    }

    private func paneContent(for pane: SettingsPane) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(pane.rawValue)
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                        Text(pane.description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if pane == .providers {
                        Button {
                            providerEditor = ProviderEditorState(profile: nil, authToken: "")
                        } label: {
                            Label("Add Provider", systemImage: "plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("settings.provider.new")
                    }
                }

                switch pane {
                case .providers:
                    providersPane
                case .general:
                    generalPane
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(settingsBackground)
    }

    private var providersPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            if appState.providerProfiles.isEmpty {
                SettingsSurface {
                    ContentUnavailableView(
                        "No providers configured",
                        systemImage: "network.slash",
                        description: Text(
                            "Add a provider for local inference, OpenRouter, or any OpenAI-compatible endpoint."
                        )
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
            } else {
                ForEach(appState.providerProfiles) { profile in
                    ProviderCard(
                        profile: profile,
                        isDefault: appState.selectedProviderProfileID == profile.id,
                        isLastUsed: appState.lastUsedProviderProfileID == profile.id,
                        canDelete: appState.providerProfiles.count > 1,
                        onUseAsDefault: {
                            appState.selectedProviderProfileID = profile.id
                            appState.lastUsedProviderProfileID = profile.id
                            appState.saveSettings()
                        },
                        onEdit: {
                            providerEditor = ProviderEditorState(
                                profile: profile,
                                authToken: appState.authToken(for: profile.id) ?? ""
                            )
                        },
                        onDelete: {
                            _ = appState.deleteProviderProfile(profile.id)
                        }
                    )
                }
            }
        }
    }

    private var generalPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsSurface(title: "Requests", subtitle: "Behavior applied to all provider calls.") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Request Timeout")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(requestTimeout))s")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }

                    Slider(value: $requestTimeout, in: 10 ... 600, step: 10)
                }
            }

            SettingsSurface(title: "Appearance", subtitle: "How PiChat looks on this device.") {
                Picker("Color Scheme", selection: $colorScheme) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                #if os(macOS)
                .pickerStyle(.inline)
                #endif
                .onChange(of: colorScheme) { _, newValue in
                    UserDefaults.standard.set(newValue, forKey: "colorScheme")
                    applyColorScheme(newValue)
                }
            }
        }
    }

    private var settingsBackground: Color {
        #if os(macOS)
            Color(nsColor: .windowBackgroundColor)
        #else
            Color(uiColor: .systemGroupedBackground)
        #endif
    }

    private func loadFromAppState() {
        requestTimeout = appState.requestTimeout
        colorScheme = UserDefaults.standard.string(forKey: "colorScheme") ?? "system"
    }

    private func applySettings() {
        appState.requestTimeout = requestTimeout
        appState.saveSettings()
    }
}

private struct ProviderCard: View {
    let profile: ProviderProfile
    let isDefault: Bool
    let isLastUsed: Bool
    let canDelete: Bool
    let onUseAsDefault: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        SettingsSurface {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "network")
                        .font(.headline)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 36, height: 36)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(profile.name)
                                .font(.headline)

                            if isDefault {
                                SettingsBadge(text: "Default")
                            }

                            if isLastUsed, !isDefault {
                                SettingsBadge(text: "Last Used")
                            }
                        }

                        Text(profile.baseURL)
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }

                    Spacer()
                }

                HStack(spacing: 10) {
                    if !isDefault {
                        Button("Use as Default") {
                            onUseAsDefault()
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    Button("Edit") {
                        onEdit()
                    }
                    .buttonStyle(.bordered)

                    Button("Delete", role: .destructive) {
                        onDelete()
                    }
                    .buttonStyle(.bordered)
                    .disabled(!canDelete)

                    Spacer()
                }
            }
        }
    }
}

private struct ProviderEditorSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let editing: ProviderProfile?

    @State private var name: String
    @State private var baseURL: String
    @State private var authToken: String

    init(editing: ProviderProfile?, initialAuthToken: String) {
        self.editing = editing
        _name = State(initialValue: editing?.name ?? "")
        _baseURL = State(initialValue: editing?.baseURL ?? "")
        _authToken = State(initialValue: initialAuthToken)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedBaseURL: String {
        baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedAuthToken: String {
        authToken.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedName.isEmpty && !trimmedBaseURL.isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    SettingsSurface(title: "Provider", subtitle: "Give this connection a clear name and endpoint.") {
                        VStack(alignment: .leading, spacing: 14) {
                            labeledField(title: "Name") {
                                TextField("OpenRouter", text: $name)
                                    .textFieldStyle(.roundedBorder)
                                    .accessibilityIdentifier("settings.provider.name")
                            }

                            labeledField(title: "Base URL") {
                                TextField("https://openrouter.ai/api/v1", text: $baseURL)
                                    .textFieldStyle(.roundedBorder)
                                    .autocorrectionDisabled()
                                    .accessibilityIdentifier("settings.provider.baseURL")
                            }
                        }
                    }

                    SettingsSurface(
                        title: "Authentication",
                        subtitle: "Stored securely outside normal settings data."
                    ) {
                        labeledField(title: "API Key") {
                            SecureField("Optional", text: $authToken)
                                .textFieldStyle(.roundedBorder)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("settings.provider.apiKey")
                        }
                    }
                }
                .padding(24)
            }
            .navigationTitle(editing == nil ? "Add Provider" : "Edit Provider")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? "Add" : "Save") {
                        let profile = ProviderProfile(
                            id: editing?.id ?? UUID().uuidString,
                            name: trimmedName,
                            kind: .openAICompatible,
                            baseURL: trimmedBaseURL
                        )
                        appState.saveProviderProfile(profile, authToken: trimmedAuthToken)
                        dismiss()
                    }
                    .disabled(!canSave)
                    .accessibilityIdentifier("settings.provider.save")
                }
            }
        }
        #if os(macOS)
        .frame(width: 460, height: 380)
        #endif
    }

    private func labeledField(title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            content()
        }
    }
}

private struct SettingsSurface<Content: View>: View {
    let title: String?
    let subtitle: String?
    @ViewBuilder let content: Content

    init(
        title: String? = nil,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                    if let subtitle {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.08))
        }
    }
}

private struct SettingsBadge: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.secondary.opacity(0.12), in: Capsule())
    }
}

@MainActor
private func applyColorScheme(_ scheme: String) {
    switch scheme {
    case "light":
        #if os(macOS)
            NSApp.appearance = NSAppearance(named: .aqua)
        #endif
    case "dark":
        #if os(macOS)
            NSApp.appearance = NSAppearance(named: .darkAqua)
        #endif
    default:
        #if os(macOS)
            NSApp.appearance = nil
        #endif
    }
}
