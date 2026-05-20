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
    #endif
    @State private var requestTimeout: Double = 60.0
    @State private var colorScheme: String = "system"
    @State private var providerEditor: ProviderEditorState?
    @State private var mcpEditor: MCPServer?

    var body: some View {
        #if os(macOS)
            NavigationSplitView {
                List(SettingsPane.allCases, id: \.self, selection: $selectedPane) { pane in
                    Label(pane.rawValue, systemImage: pane.icon)
                }
                .listStyle(.sidebar)
                .navigationSplitViewColumnWidth(min: 140, ideal: 160, max: 200)
            } detail: {
                paneContent(for: selectedPane ?? .providers)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationSplitViewStyle(.balanced)
            .frame(minWidth: 660, minHeight: 440)
            .accessibilityIdentifier("settings.root")
            .sheet(item: $providerEditor) { editor in
                ProviderEditorSheet(editing: editor.profile, initialAuthToken: editor.authToken)
                    .environment(appState)
            }
            .sheet(item: $mcpEditor) { server in
                MCPEditorSheet(server: server) { saved in
                    appState.saveMCPServer(saved)
                }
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
                    headerActionButton(for: pane)
                }

                switch pane {
                case .dashboard: dashboardPane
                case .providers: providersPane
                case .mcp: mcpPane
                case .general: generalPane
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
                value: "\(appState.providerProfiles.count)",
                icon: "network"
            )
            DashboardStatTile(
                label: "Sessions",
                value: "\(appState.sessions.count)",
                icon: "bubble.left.and.bubble.right"
            )
            DashboardStatTile(
                label: "MCP Servers",
                value: "\(appState.mcpServers.count)",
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
                        canDelete: appState.providerProfiles.count > 1,
                        hasToken: appState.authToken(for: profile.id) != nil,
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

    // MARK: - MCP Pane

    private var mcpPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            if appState.mcpServers.isEmpty {
                SettingsSurface {
                    ContentUnavailableView(
                        "No MCP Servers",
                        systemImage: "cpu.fill",
                        description: Text("Add an MCP server to use remote tools in your chats.")
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
            } else {
                ForEach(appState.mcpServers) { server in
                    MCPServerRow(
                        server: server,
                        onEdit: { mcpEditor = server },
                        onToggle: {
                            var updated = server
                            updated.enabled.toggle()
                            appState.saveMCPServer(updated)
                        },
                        onDelete: { appState.deleteMCPServer(server.id) }
                    )
                }
            }
        }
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

// MARK: - Provider Card

private struct ProviderCard: View {
    let profile: ProviderProfile
    let canDelete: Bool
    let hasToken: Bool
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var isReachable: Bool?

    var body: some View {
        SettingsSurface {
            HStack(spacing: 12) {
                // Icon with live status dot
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "network")
                        .font(.headline)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 36, height: 36)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))

                    Circle()
                        .fill(statusColor)
                        .frame(width: 9, height: 9)
                        .shadow(color: statusColor.opacity(0.5), radius: isReachable == true ? 3 : 0)
                        .offset(x: 4, y: -4)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(profile.name)
                            .font(.headline)
                        if hasToken {
                            Image(systemName: "key.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.green)
                        }
                    }
                    Text(profile.baseURL)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                Spacer()

                HStack(spacing: 10) {
                    Button("Edit") { onEdit() }
                        .buttonStyle(.bordered)

                    Button("Delete", role: .destructive) { onDelete() }
                        .buttonStyle(.bordered)
                        .disabled(!canDelete)
                }
            }
        }
        .task { await checkReachability() }
    }

    private var statusColor: Color {
        switch isReachable {
        case .some(true): .green
        case .some(false): .red
        case .none: Color.gray.opacity(0.4)
        }
    }

    private func checkReachability() async {
        guard let base = URL(string: profile.baseURL) else {
            isReachable = false
            return
        }
        let probe = base.appendingPathComponent("models/local")
        var request = URLRequest(url: probe)
        request.timeoutInterval = 5
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            isReachable = (response as? HTTPURLResponse).map { (200 ... 299).contains($0.statusCode) }
        } catch {
            isReachable = false
        }
    }
}

// MARK: - MCP Server Row

private struct MCPServerRow: View {
    let server: MCPServer
    let onEdit: () -> Void
    let onToggle: () -> Void
    let onDelete: () -> Void

    var body: some View {
        SettingsSurface {
            HStack(spacing: 12) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: server.transport == .httpSSE ? "network" : "terminal")
                        .font(.headline)
                        .foregroundStyle(server.enabled ? Color.accentColor : .secondary)
                        .frame(width: 36, height: 36)
                        .background(
                            (server.enabled ? Color.accentColor : Color.secondary).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                    Circle()
                        .fill(server.enabled ? Color.green : Color.red)
                        .frame(width: 9, height: 9)
                        .shadow(
                            color: (server.enabled ? Color.green : Color.red).opacity(0.5),
                            radius: server.enabled ? 3 : 0
                        )
                        .offset(x: 4, y: -4)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(server.name)
                            .font(.headline)
                        SettingsBadge(text: server.transport == .httpSSE ? "HTTP" : "STDIO")
                        if !server.enabled {
                            SettingsBadge(text: "Disabled")
                        }
                    }
                    Text(server.url)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                Spacer()

                Toggle(
                    "",
                    isOn: Binding(get: { server.enabled }, set: { _ in onToggle() })
                )
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)

                Button { onEdit() } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.plain)
                .help("Edit")

                Button(role: .destructive) { onDelete() } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .help("Delete")
            }
        }
    }
}

// MARK: - Dashboard Stat Tile

private struct DashboardStatTile: View {
    let label: String
    let value: String
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(Color.accentColor)
            Text(value)
                .font(.system(size: 28, weight: .bold, design: .rounded))
            Text(label)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.08))
        }
    }
}

// MARK: - Settings Surface

struct SettingsSurface<Content: View>: View {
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

// MARK: - Settings Badge

struct SettingsBadge: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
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
