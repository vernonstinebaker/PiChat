import PiChat
import SwiftUI

struct SettingsDashboardPane: View {
    @Environment(AppState.self) private var appState

    var body: some View {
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
}

struct SettingsProvidersPane: View {
    @Environment(AppState.self) private var appState
    @Binding var selectedProviderForModels: ProviderProfile?
    let onEdit: (ProviderProfile) -> Void

    var body: some View {
        List {
            if appState.providerService.providerProfiles.isEmpty {
                emptyState
            } else {
                ForEach(appState.providerService.providerProfiles) { profile in
                    providerRow(profile)
                }
                .onMove { appState.moveProviderProfile(from: $0, to: $1) }
            }
        }
        .listStyle(.inset)
        .accessibilityIdentifier("settings.providers.list")
    }

    private var emptyState: some View {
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

    private func providerRow(_ profile: ProviderProfile) -> some View {
        Button {
            selectedProviderForModels = profile
        } label: {
            let authToken = appState.cachedAuthToken(for: profile.id)
            ProviderCard(
                profile: profile,
                hasToken: authToken != nil,
                authToken: authToken,
                modelCount: appState.modelCount(for: profile.id),
                onEdit: { onEdit(profile) },
                onDelete: { deleteProvider(profile) }
            )
        }
        .buttonStyle(.plain)
        .onTapGesture(count: 2) { onEdit(profile) }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            providerSwipeActions(profile)
        }
        .contextMenu {
            providerContextMenu(profile)
        }
    }

    @ViewBuilder
    private func providerSwipeActions(_ profile: ProviderProfile) -> some View {
        if appState.providerService.providerProfiles.count > 1 {
            Button(role: .destructive) {
                deleteProvider(profile)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        Button {
            onEdit(profile)
        } label: {
            Label("Edit", systemImage: "pencil")
        }
        .tint(.blue)
    }

    @ViewBuilder
    private func providerContextMenu(_ profile: ProviderProfile) -> some View {
        Button("Edit") { onEdit(profile) }
        if appState.providerService.providerProfiles.count > 1 {
            Divider()
            Button("Delete", role: .destructive) {
                deleteProvider(profile)
            }
        }
    }

    private func deleteProvider(_ profile: ProviderProfile) {
        if appState.providerService.providerProfiles.count > 1 {
            _ = appState.deleteProviderProfile(profile.id)
        }
    }
}

struct SettingsMCPPane: View {
    @Environment(AppState.self) private var appState
    let onEdit: (MCPServer) -> Void

    var body: some View {
        List {
            if isUITestMode {
                diagnosticsSection
            }
            if appState.mcpService.mcpServers.isEmpty {
                emptyState
            } else {
                summarySection
                ForEach(appState.mcpService.mcpServers) { server in
                    serverRow(server)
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

    private var isUITestMode: Bool {
        ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MODE"] == "1"
    }

    private var diagnosticsSection: some View {
        Section {
            Text(
                appState.mcpService.uiTestMCPDiagnostics.isEmpty ? "ui-test-mcp: none" : appState.mcpService
                    .uiTestMCPDiagnostics
            )
            .font(.caption2.monospaced())
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("settings.mcp.uiTest.diagnostics")
        }
    }

    private var emptyState: some View {
        ContentUnavailableView(
            "No MCP Servers",
            systemImage: "cpu.fill",
            description: Text("Add an MCP server to use remote tools in your chats.")
        )
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private var summarySection: some View {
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
    }

    private func serverRow(_ server: MCPServer) -> some View {
        MCPServerRow(
            server: server,
            health: appState.mcpService.mcpServerHealth[server.id] ?? .unknown,
            tools: appState.mcpService.mcpToolCache[server.id] ?? [],
            onEdit: { onEdit(server) },
            onDelete: { appState.deleteMCPServer(server.id) }
        )
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            serverSwipeActions(server)
        }
        .contextMenu {
            serverContextMenu(server)
        }
    }

    @ViewBuilder
    private func serverSwipeActions(_ server: MCPServer) -> some View {
        Button(role: .destructive) {
            appState.deleteMCPServer(server.id)
        } label: {
            Label("Delete", systemImage: "trash")
        }
        Button {
            onEdit(server)
        } label: {
            Label("Edit", systemImage: "pencil")
        }
        .tint(.blue)
    }

    @ViewBuilder
    private func serverContextMenu(_ server: MCPServer) -> some View {
        Button("Edit") { onEdit(server) }
        Divider()
        Button("Delete", role: .destructive) {
            appState.deleteMCPServer(server.id)
        }
    }
}
