import AppKit
import PiChat
import SwiftUI

// MARK: - Provider Card

struct ProviderCard: View {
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
                    .background {
                        Color.accentColor.opacity(0.12)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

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
                        .background {
                            Color.secondary.opacity(0.08)
                                .clipShape(Capsule())
                        }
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

struct MCPServerRow: View {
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

    private var transportSymbol: String {
        switch server.transportConfig {
        case .http:
            "network"
        case .stdio:
            "terminal"
        }
    }

    private var transportBadge: String {
        switch server.transportConfig {
        case .http:
            "HTTP"
        case .stdio:
            "STDIO"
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
                        Image(systemName: transportSymbol)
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
                            SettingsBadge(text: transportBadge)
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
                            .background {
                                Color.secondary.opacity(0.08)
                                    .clipShape(Capsule())
                            }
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

struct DashboardStatTile: View {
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
            .background {
                color.opacity(0.12)
                    .clipShape(Capsule())
            }
    }
}

// MARK: - Color Scheme Helper

@MainActor
func applyColorScheme(_ scheme: String) {
    switch scheme {
    case "light":
        NSApp.appearance = NSAppearance(named: .aqua)
    case "dark":
        NSApp.appearance = NSAppearance(named: .darkAqua)
    default:
        NSApp.appearance = nil
    }
}
