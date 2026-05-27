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
                        .accessibilityIdentifier("settings.sidebar.\(pane.rawValue.lowercased())")
                }
                .listStyle(.sidebar)
                .navigationSplitViewColumnWidth(min: 140, ideal: 160, max: 200)
            } detail: {
                NavigationStack {
                    paneContent(for: selectedPane ?? .providers)
                        .navigationDestination(for: ProviderProfile.self) { profile in
                            ProviderModelsView(
                                profile: profile,
                                authToken: appState.authToken(for: profile.id)
                            )
                            .environment(appState)
                        }
                }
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
        List {
            if appState.providerProfiles.isEmpty {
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
                ForEach(appState.providerProfiles) { profile in
                    NavigationLink(value: profile) {
                        ProviderCard(
                            profile: profile,
                            hasToken: appState.authToken(for: profile.id) != nil,
                            authToken: appState.authToken(for: profile.id),
                            modelCount: appState.modelCount(for: profile.id),
                            onEdit: { editProvider(profile) },
                            onDelete: {
                                if appState.providerProfiles.count > 1 {
                                    _ = appState.deleteProviderProfile(profile.id)
                                }
                            }
                        )
                    }
                    .buttonStyle(.plain)
                    .onTapGesture(count: 2) { editProvider(profile) }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        if appState.providerProfiles.count > 1 {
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
                        if appState.providerProfiles.count > 1 {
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
                    Text(appState.uiTestMCPDiagnostics.isEmpty ? "ui-test-mcp: none" : appState.uiTestMCPDiagnostics)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.mcp.uiTest.diagnostics")
                }
            }

            if appState.mcpServers.isEmpty {
                ContentUnavailableView(
                    "No MCP Servers",
                    systemImage: "cpu.fill",
                    description: Text("Add an MCP server to use remote tools in your chats.")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } else {
                ForEach(appState.mcpServers) { server in
                    MCPServerRow(
                        server: server,
                        health: appState.mcpServerHealth[server.id] ?? .unknown,
                        tools: appState.mcpToolCache[server.id] ?? [],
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
    let hasToken: Bool
    let authToken: String?
    let modelCount: Int
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var isReachable: Bool?

    var body: some View {
        HStack(spacing: 12) {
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

            HStack(spacing: 12) {
                if modelCount > 0 {
                    Text("\(modelCount)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.secondary.opacity(0.08), in: Capsule())
                        .accessibilityLabel("\(modelCount) models")
                }

                Button(action: onEdit) {
                    Image(systemName: "pencil")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("provider.edit")

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("provider.delete")
            }
        }
        .padding(.vertical, 4)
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
        let probe = base.appendingPathComponent("models")
        var request = URLRequest(url: probe)
        request.timeoutInterval = 5
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let authToken, !authToken.isEmpty {
            request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }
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
    let health: MCPServerHealthState
    let tools: [MCPToolInfo]
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var expanded = false

    private var statusColor: Color {
        guard server.enabled else { return Color.gray.opacity(0.4) }
        switch health {
        case .healthy:
            return .green
        case .unhealthy:
            return .red
        case .unknown:
            return Color.gray.opacity(0.4)
        }
    }

    private var statusDescription: String {
        if !server.enabled {
            return "disabled"
        }

        switch health {
        case .healthy:
            return "healthy"
        case .unhealthy:
            return "unhealthy"
        case .unknown:
            return "unknown"
        }
    }

    private var rowIdentifier: String {
        "mcp.server.row.\(server.name)"
    }

    private var healthIdentifier: String {
        "\(rowIdentifier).health"
    }

    private var toolsToggleIdentifier: String {
        "\(rowIdentifier).tools.toggle"
    }

    private var editIdentifier: String {
        "\(rowIdentifier).edit"
    }

    private var deleteIdentifier: String {
        "\(rowIdentifier).delete"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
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
                            .fill(statusColor)
                            .frame(width: 9, height: 9)
                            .shadow(
                                color: statusColor.opacity(0.5),
                                radius: health == .healthy ? 3 : 0
                            )
                            .offset(x: 4, y: -4)
                    }
                    .accessibilityIdentifier(healthIdentifier)
                    .accessibilityValue(statusDescription)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(server.name)
                                .font(.headline)
                            SettingsBadge(text: server.transport == .httpSSE ? "HTTP" : "STDIO")
                            if !server.enabled {
                                SettingsBadge(text: "Disabled")
                            }
                        }
                        Text(server.detailText)
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }

                    Spacer()
                }
                .contentShape(Rectangle())
                .onTapGesture { onEdit() }

                HStack(spacing: 12) {
                    if !tools.isEmpty {
                        Button {
                            expanded.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Text("\(tools.count)")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.secondary)
                                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.secondary.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(tools.count) tools")
                        .accessibilityValue(expanded ? "expanded" : "collapsed")
                        .accessibilityIdentifier("mcp.server.tools.toggle")
                        .accessibilityIdentifier(toolsToggleIdentifier)
                    }

                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("mcp.server.edit")
                    .accessibilityIdentifier(editIdentifier)

                    Button(role: .destructive, action: onDelete) {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("mcp.server.delete")
                    .accessibilityIdentifier(deleteIdentifier)
                }
            }
            .padding(.vertical, 4)

            if expanded, !tools.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Divider().padding(.vertical, 6)
                    ForEach(tools, id: \.name) { tool in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tool.name)
                                .font(.caption.monospaced())
                                .fontWeight(.semibold)
                            if !tool.description.isEmpty {
                                Text(tool.description)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        .padding(.vertical, 4)
                        .padding(.leading, 48)
                        if tool.name != tools.last?.name {
                            Divider().padding(.leading, 48)
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(rowIdentifier)
        .accessibilityValue(statusDescription)
        .accessibilityLabel(server.name)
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
