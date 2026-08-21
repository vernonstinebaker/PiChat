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

private struct SettingsPathEntry: Identifiable {
    let id: UUID
    var value: String

    init(id: UUID = UUID(), value: String) {
        self.id = id
        self.value = value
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

            switch pane {
            case .dashboard:
                ScrollView {
                    dashboardPane
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            case .providers:
                providersPane
            case .mcp:
                mcpPane
            case .general:
                ScrollView {
                    generalPane
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(settingsBackground)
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
        default:
            EmptyView()
        }
    }

    // MARK: - Dashboard Pane

    private var dashboardPane: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
            DashboardStatTile(
                label: "Providers",
                value: "\(appState.providerService.providerProfiles.count)",
                icon: "network"
            )
            DashboardStatTile(
                label: "Sessions",
                value: "\(appState.sessionService.sessions.count)",
                icon: "bubble.left.and.bubble.right"
            )
            DashboardStatTile(
                label: "MCP Servers",
                value: "\(appState.mcpService.mcpServers.count)",
                icon: "cpu.fill"
            )
            DashboardStatTile(
                label: "Version",
                value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—",
                icon: "info.circle"
            )
        }
    }

    // MARK: - Providers Pane

    private var providersPane: some View {
        List {
            if appState.providerService.providerProfiles.isEmpty {
                ContentUnavailableView(
                    "No providers configured",
                    systemImage: "network.slash",
                    description: Text(
                        "Add a provider for local inference, OpenRouter, or any OpenAI-compatible endpoint."
                    )
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } else {
                ForEach(appState.providerService.providerProfiles) { profile in
                    Button {
                        selectedProviderForModels = profile
                    } label: {
                        let authToken = appState.cachedAuthToken(for: profile.id)
                        ProviderCard(
                            profile: profile,
                            hasToken: authToken != nil,
                            authToken: authToken,
                            modelCount: appState.modelCount(for: profile.id),
                            onEdit: { editProvider(profile) },
                            onDelete: {
                                if appState.providerService.providerProfiles.count > 1 {
                                    _ = appState.deleteProviderProfile(profile.id)
                                }
                            }
                        )
                    }
                    .buttonStyle(.plain)
                    .onTapGesture(count: 2) { editProvider(profile) }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        if appState.providerService.providerProfiles.count > 1 {
                            Button(role: .destructive) {
                                _ = appState.deleteProviderProfile(profile.id)
                            } label: { Label("Delete", systemImage: "trash") }
                        }
                        Button { editProvider(profile) }
                            label: { Label("Edit", systemImage: "pencil") }
                            .tint(.blue)
                    }
                    .contextMenu {
                        Button("Edit") { editProvider(profile) }
                        if appState.providerService.providerProfiles.count > 1 {
                            Divider()
                            Button("Delete", role: .destructive) {
                                _ = appState.deleteProviderProfile(profile.id)
                            }
                        }
                    }
                }
                .onMove { appState.moveProviderProfile(from: $0, to: $1) }
            }
        }
        .listStyle(.inset)
        .accessibilityIdentifier("settings.providers.list")
    }

    private func editProvider(_ profile: ProviderProfile) {
        providerEditor = ProviderEditorState(
            profile: profile,
            authToken: appState.authToken(for: profile.id) ?? ""
        )
    }

    // MARK: - MCP Pane

    private var mcpPane: some View {
        List {
            if ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MODE"] == "1" {
                Section {
                    Text(appState.mcpService.uiTestMCPDiagnostics.isEmpty ? "ui-test-mcp: none" : appState.mcpService
                        .uiTestMCPDiagnostics)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.mcp.uiTest.diagnostics")
                }
            }

            if appState.mcpService.mcpServers.isEmpty {
                ContentUnavailableView(
                    "No MCP Servers",
                    systemImage: "cpu.fill",
                    description: Text("Add an MCP server to use remote tools in your chats.")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } else {
                Section {
                    HStack {
                        let activeTools = appState.mcpService.mcpActiveTools.count
                        let healthy = appState.mcpService.mcpServerHealth.values.filter { $0 == .healthy }.count
                        Text("\(activeTools) tools · \(healthy) servers online")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            Task { await appState.mcpService.refreshMCPTools() }
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        .accessibilityIdentifier("settings.mcp.refresh")
                    }
                }
                ForEach(appState.mcpService.mcpServers) { server in
                    MCPServerRow(
                        server: server,
                        health: appState.mcpService.mcpServerHealth[server.id] ?? .unknown,
                        tools: appState.mcpService.mcpToolCache[server.id] ?? [],
                        onEdit: { mcpEditor = server },
                        onDelete: { appState.deleteMCPServer(server.id) }
                    )
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) { appState.deleteMCPServer(server.id) }
                            label: { Label("Delete", systemImage: "trash") }
                        Button { mcpEditor = server }
                            label: { Label("Edit", systemImage: "pencil") }
                            .tint(.blue)
                    }
                    .contextMenu {
                        Button("Edit") { mcpEditor = server }
                        Divider()
                        Button("Delete", role: .destructive) { appState.deleteMCPServer(server.id) }
                    }
                }
            }
        }
        .listStyle(.inset)
        .accessibilityIdentifier("settings.mcp.list")
        .onAppear {
            // Health/counts snapshot at launch can be stale after backend
            // restarts; re-poll whenever the pane is opened.
            Task { await appState.mcpService.refreshMCPTools() }
        }
    }

    // MARK: - General Pane

    private var generalPane: some View {
        SettingsGeneralPane(
            requestTimeout: $requestTimeout,
            colorScheme: $colorScheme,
            compactionEnabled: $compactionEnabled,
            compactionThreshold: $compactionThreshold,
            pathEntries: $pathEntries
        )
    }

    private var settingsBackground: Color {
        Color(nsColor: .windowBackgroundColor)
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

    private func formatTokenCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return "\(count / 1_000_000)M (\(count.formatted()))"
        } else if count >= 1000 {
            return "\(count / 1000)K (\(count.formatted()))"
        }
        return count.formatted()
    }
}

private struct SettingsGeneralPane: View {
    @Binding var requestTimeout: Double
    @Binding var colorScheme: String
    @Binding var compactionEnabled: Bool
    @Binding var compactionThreshold: Double
    @Binding var pathEntries: [SettingsPathEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            requestSettings
            contextSettings
            appearanceSettings
            SettingsEnvironmentPathEditor(pathEntries: $pathEntries)
        }
    }

    private var requestSettings: some View {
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
    }

    private var contextSettings: some View {
        SettingsSurface(title: "Context", subtitle: "Automatic compaction of long conversations.") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Compact long conversations", isOn: $compactionEnabled)

                if compactionEnabled {
                    HStack {
                        Text("Compaction Threshold")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int((compactionThreshold * 100).rounded()))%")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }

                    Slider(value: $compactionThreshold, in: 0.5 ... 0.95, step: 0.05)

                    Text("When a conversation approaches this fraction of the model's "
                        + "context window, older messages are summarized automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var appearanceSettings: some View {
        SettingsSurface(title: "Appearance", subtitle: "How PiChat looks on this device.") {
            Picker("Color Scheme", selection: $colorScheme) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .pickerStyle(.segmented)
            .onChange(of: colorScheme) { _, newValue in
                UserDefaults.standard.set(newValue, forKey: "colorScheme")
                applyColorScheme(newValue)
            }
        }
    }
}

private struct SettingsEnvironmentPathEditor: View {
    @Binding var pathEntries: [SettingsPathEntry]

    var body: some View {
        SettingsSurface(
            title: "Environment",
            subtitle: "Additional directories prepended to PATH for shell commands."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach($pathEntries) { $entry in
                    HStack(spacing: 8) {
                        TextField(
                            "",
                            text: $entry.value,
                            prompt: Text("/opt/homebrew/bin").foregroundStyle(.tertiary)
                        )
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        Button {
                            pathEntries.removeAll { $0.id == entry.id }
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Button {
                    pathEntries.append(SettingsPathEntry(value: ""))
                } label: {
                    Label("Add PATH Directory", systemImage: "plus.circle")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)

                if !pathEntries.isEmpty {
                    Button {
                        pathEntries.removeAll()
                    } label: {
                        Label("Clear All", systemImage: "xmark.circle")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }
}
