import PIChat
import SwiftUI
#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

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

    #if os(macOS)
        @State private var selectedPane: SettingsPane? = .providers
        @State private var selectedProviderForModels: ProviderProfile?
    #endif
    @State private var requestTimeout: Double = 60.0
    @State private var contextWindow: Int = 32768
    @State private var isContextOverriding: Bool = false
    @State private var colorScheme: String = "system"
    @State private var pathEntries: [String] = []
    @State private var providerEditor: ProviderEditorState?
    @State private var mcpEditor: MCPServer?

    var body: some View {
        #if os(macOS)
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
                    onSave: { profile, token in
                        appState.saveProviderProfile(profile, authToken: token)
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
                    authToken: appState.authToken(for: profile.id)
                )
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
                .navigationDestination(for: ProviderProfile.self) { profile in
                    ProviderModelsView(
                        profile: profile,
                        authToken: appState.authToken(for: profile.id)
                    )
                    .environment(appState)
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
                ProviderEditorSheet(
                    editing: editor.profile,
                    initialAuthToken: editor.authToken,
                    onSave: { profile, token in
                        appState.saveProviderProfile(profile, authToken: token)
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
            .onAppear { loadFromAppState() }
        #endif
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
                    #if os(macOS)
                        Button {
                            selectedProviderForModels = profile
                        } label: {
                            ProviderCard(
                                profile: profile,
                                hasToken: appState.authToken(for: profile.id) != nil,
                                authToken: appState.authToken(for: profile.id),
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
                    #else
                        NavigationLink(value: profile) {
                            ProviderCard(
                                profile: profile,
                                hasToken: appState.authToken(for: profile.id) != nil,
                                authToken: appState.authToken(for: profile.id),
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
                    #endif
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
                    Text(appState.mcpService.uiTestMCPDiagnostics.isEmpty ? "ui-test-mcp: none" : appState.mcpService.uiTestMCPDiagnostics)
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
    }

    // MARK: - General Pane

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
                .pickerStyle(.segmented)
                .onChange(of: colorScheme) { _, newValue in
                    UserDefaults.standard.set(newValue, forKey: "colorScheme")
                    applyColorScheme(newValue)
                }
            }

            ContextSettingsSection(
                contextWindow: $contextWindow,
                isOverriding: $isContextOverriding,
                autoDetectedContext: autoDetectedContext,
                sourceLabel: contextSourceLabel,
                formatTokenCount: formatTokenCount
            )

            SettingsSurface(
                title: "Environment",
                subtitle: "Additional directories prepended to PATH for shell commands."
            ) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(pathEntries.indices, id: \.self) { index in
                        HStack(spacing: 8) {
                            TextField(
                                "",
                                text: $pathEntries[index],
                                prompt: Text("/opt/homebrew/bin").foregroundStyle(.tertiary)
                            )
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            Button {
                                pathEntries.remove(at: index)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        pathEntries.append("")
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

    private var settingsBackground: Color {
        #if os(macOS)
            Color(nsColor: .windowBackgroundColor)
        #else
            Color(uiColor: .systemGroupedBackground)
        #endif
    }

    private func loadFromAppState() {
        requestTimeout = appState.requestTimeout
        contextWindow = appState.contextWindow
        colorScheme = UserDefaults.standard.string(forKey: "colorScheme") ?? "system"
        pathEntries = AppSettings.additionalPathEntries
    }

    private var autoDetectedContext: Int? {
        let modelID = appState.modelName
        guard !modelID.isEmpty else { return nil }
        return ModelFormatConfig.detect(for: modelID).contextWindow
    }

    private var contextSourceLabel: String {
        if let auto = autoDetectedContext, auto == contextWindow {
            return "Auto-detected from model ID."
        }
        if let auto = autoDetectedContext, auto != contextWindow {
            return "Custom override (auto-detected: \(formatTokenCount(auto)))."
        }
        return "No auto-detection available for this model."
    }

    private func applySettings() {
        appState.requestTimeout = requestTimeout
        appState.contextWindow = contextWindow
        AppSettings.additionalPathEntries = pathEntries.filter { !$0.isEmpty }
        appState.saveSettings()
    }

    private func formatTokenCount(_ count: Int) -> String {
        if count >= 1000000 {
            return "\(count / 1000000)M (\(count.formatted()))"
        } else if count >= 1_000 {
            return "\(count / 1_000)K (\(count.formatted()))"
        }
        return count.formatted()
    }
}

private struct ContextSettingsSection: View {
    @Binding var contextWindow: Int
    @Binding var isOverriding: Bool
    let autoDetectedContext: Int?
    let sourceLabel: String
    let formatTokenCount: (Int) -> String

    var body: some View {
        SettingsSurface(
            title: "Context",
            subtitle: "Model context window. Compaction triggers at 80% of this value."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Context Window")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(formatTokenCount(contextWindow))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Text(sourceLabel)
                    .font(.caption)
                    .foregroundStyle(.tertiary)

                if isOverriding {
                    Picker("Context Window", selection: $contextWindow) {
                        Text("4K (4,096)").tag(4096)
                        Text("8K (8,192)").tag(8192)
                        Text("16K (16,384)").tag(16384)
                        Text("32K (32,768)").tag(32768)
                        Text("64K (65,536)").tag(65536)
                        Text("100K (100,000)").tag(100000)
                        Text("128K (128,000)").tag(128000)
                        Text("200K (200,000)").tag(200000)
                    }
                    .pickerStyle(.menu)

                    HStack(spacing: 12) {
                        if let auto = autoDetectedContext, auto != contextWindow {
                            Button("Reset to auto-detected") {
                                contextWindow = auto
                            }
                            .buttonStyle(.link)
                        }
                        Button("Done") {
                            isOverriding = false
                        }
                        .buttonStyle(.link)
                    }
                } else {
                    Button("Override…") {
                        isOverriding = true
                    }
                    .buttonStyle(.link)
                }
            }
        }
    }
}
