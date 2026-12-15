import AppKit
import PiChat
import SwiftUI

private enum SettingsPane: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case providers = "Providers"
    case mcp = "MCP"
    case general = "General"

    var id: Self {
        self
    }

    var icon: String {
        switch self {
        case .dashboard: "gauge"
        case .providers: "network"
        case .mcp: "cpu.fill"
        case .general: "gearshape"
        }
    }

    var description: String {
        switch self {
        case .dashboard:
            "Overview of your PiChat setup."
        case .providers:
            "Manage provider connections, credentials, and defaults for new chats."
        case .mcp:
            "Configure Model Context Protocol servers for tool access."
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

    @State private var selectedPane: SettingsPane? = .providers
    @State private var selectedProviderForModels: ProviderProfile?
    @State private var requestTimeout: Double = 60.0
    @State private var colorScheme: String = "system"
    @State private var compactionEnabled: Bool = true
    @State private var compactionThreshold: Double = 0.85
    @State private var pathEntries: [SettingsPathEntry] = []
    @State private var providerEditor: ProviderEditorState?
    @State private var mcpEditor: MCPServer?

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, id: \.self, selection: $selectedPane) { pane in
                Label(pane.rawValue, systemImage: pane.icon)
                    .accessibilityIdentifier("settings.sidebar.\(pane.rawValue.lowercased())")
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 140, ideal: 160, max: 200)
        } detail: {
            paneContent(for: selectedPane ?? .providers)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 660, idealWidth: 720, minHeight: 560, idealHeight: 620)
        .accessibilityIdentifier("settings.root")
        .sheet(item: $providerEditor) { editor in
            ProviderEditorSheet(
                editing: editor.profile,
                initialAuthToken: editor.authToken,
                onSave: { profile, token, catalog in
                    appState.saveProviderProfile(profile, authToken: token, catalog: catalog)
                    providerEditor = nil
                },
                onCancel: {
                    providerEditor = nil
                }
            )
            .environment(appState)
        }
        .sheet(item: $mcpEditor) { server in
            MCPEditorSheet(server: server) { saved in
                appState.saveMCPServer(saved)
            }
            .environment(appState)
        }
        .sheet(item: $selectedProviderForModels) { profile in
            ProviderModelsView(
                profile: profile,
                authTokenProvider: { appState.authToken(for: profile.id) }
            )
            .environment(appState)
        }
        .onAppear { loadFromAppState() }
        .onDisappear { applySettings() }
    }

    private func paneContent(for pane: SettingsPane) -> some View {
        VStack(spacing: 0) {
            paneHeader(for: pane)
            paneBody(for: pane)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(settingsBackground)
    }

    private func paneHeader(for pane: SettingsPane) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(pane.rawValue)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                Text(pane.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            headerActionButton(for: pane)
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private func paneBody(for pane: SettingsPane) -> some View {
        switch pane {
        case .dashboard:
            ScrollView {
                SettingsDashboardPane()
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .providers:
            SettingsProvidersPane(
                selectedProviderForModels: $selectedProviderForModels,
                onEdit: editProvider
            )
        case .mcp:
            SettingsMCPPane { server in
                mcpEditor = server
            }
        case .general:
            ScrollView {
                SettingsGeneralPane(
                    requestTimeout: $requestTimeout,
                    colorScheme: $colorScheme,
                    compactionEnabled: $compactionEnabled,
                    compactionThreshold: $compactionThreshold,
                    pathEntries: $pathEntries
                )
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func headerActionButton(for pane: SettingsPane) -> some View {
        switch pane {
        case .providers:
            Button {
                providerEditor = ProviderEditorState(profile: nil, authToken: "")
            } label: {
                Label("Add Provider", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("settings.provider.new")
        case .mcp:
            Button {
                mcpEditor = MCPServer()
            } label: {
                Label("Add Server", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("settings.mcp.new")
        case .dashboard, .general:
            EmptyView()
        }
    }

    private var settingsBackground: Color {
        Color(nsColor: .windowBackgroundColor)
    }

    private func editProvider(_ profile: ProviderProfile) {
        providerEditor = ProviderEditorState(
            profile: profile,
            authToken: appState.authToken(for: profile.id) ?? ""
        )
    }

    private func loadFromAppState() {
        requestTimeout = appState.requestTimeout
        colorScheme = UserDefaults.standard.string(forKey: "colorScheme") ?? "system"
        compactionEnabled = AppSettings.contextCompactionEnabled
        compactionThreshold = AppSettings.contextCompactionThreshold
        pathEntries = AppSettings.additionalPathEntries.map { SettingsPathEntry(value: $0) }
    }

    private func applySettings() {
        appState.requestTimeout = requestTimeout
        AppSettings.contextCompactionEnabled = compactionEnabled
        AppSettings.contextCompactionThreshold = compactionThreshold
        AppSettings.additionalPathEntries = pathEntries.map(\.value)
        appState.saveSettings()
    }
}
