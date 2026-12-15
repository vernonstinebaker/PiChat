import PiChat
import SwiftUI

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
            mainRow
            if expanded, !tools.isEmpty {
                toolList
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(rowIdentifier)
        .accessibilityValue(statusDescription)
        .accessibilityLabel(server.name)
    }

    private var mainRow: some View {
        HStack(spacing: 12) {
            tappableHeader
            actionButtons
        }
        .padding(.vertical, 4)
    }

    private var tappableHeader: some View {
        HStack(spacing: 12) {
            statusIcon
            titleStack
            Spacer()
        }
        .contentShape(Rectangle())
        .onTapGesture { onEdit() }
    }

    private var statusIcon: some View {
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
    }

    private var titleStack: some View {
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
    }

    private var actionButtons: some View {
        HStack(spacing: 12) {
            if !tools.isEmpty {
                toolsToggleButton
            }
            editButton
            deleteButton
        }
    }

    private var toolsToggleButton: some View {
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

    private var editButton: some View {
        Button(action: onEdit) {
            Image(systemName: "pencil")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("mcp.server.edit")
        .accessibilityIdentifier(editIdentifier)
    }

    private var deleteButton: some View {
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

private extension MCPServerRow {
    private var toolList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider().padding(.vertical, 6)
            ForEach(Array(tools.enumerated()), id: \.element.name) { index, tool in
                toolRow(tool)
                if index < tools.count - 1 {
                    Divider().padding(.leading, 48)
                }
            }
        }
        .transition(.opacity)
    }

    private func toolRow(_ tool: MCPToolInfo) -> some View {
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
    }
}
