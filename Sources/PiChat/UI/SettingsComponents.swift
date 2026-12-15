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

    private enum ReachabilityState: Equatable {
        case unknown
        case reachable
        case unreachable
    }

    @State private var reachability: ReachabilityState = .unknown

    var body: some View {
        HStack(spacing: 12) {
            statusIcon
            infoView
            Spacer()
            actionsView
        }
        .padding(.vertical, 4)
        .task { await checkReachability() }
    }

    private var statusIcon: some View {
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
                .shadow(color: statusColor.opacity(0.5), radius: reachability == .reachable ? 3 : 0)
                .offset(x: 4, y: -4)
        }
    }

    private var infoView: some View {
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
    }

    private var actionsView: some View {
        HStack(spacing: 12) {
            if modelCount > 0 {
                modelCountBadge
            }
            editButton
            deleteButton
        }
    }

    private var modelCountBadge: some View {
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

    private var editButton: some View {
        Button(action: onEdit) {
            Image(systemName: "pencil")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("provider.edit")
    }

    private var deleteButton: some View {
        Button(role: .destructive, action: onDelete) {
            Image(systemName: "trash")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("provider.delete")
    }

    private var statusColor: Color {
        switch reachability {
        case .reachable: .green
        case .unreachable: .red
        case .unknown: Color.gray.opacity(0.4)
        }
    }

    private func checkReachability() async {
        guard let base = URL(string: profile.baseURL) else {
            reachability = .unreachable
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
            if let isSuccess = (response as? HTTPURLResponse).map({ (200 ... 299).contains($0.statusCode) }) {
                reachability = isSuccess ? .reachable : .unreachable
            } else {
                reachability = .unknown
            }
        } catch {
            reachability = .unreachable
        }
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

// MARK: - Settings Error Notice

struct SettingsErrorNotice: View {
    let message: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.red)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            Color.red.opacity(0.08)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }
}

// MARK: - Color Scheme Helper

@MainActor
func applyColorScheme(_ scheme: String) {
    if scheme == "light" {
        NSApp.appearance = NSAppearance(named: .aqua)
    } else if scheme == "dark" {
        NSApp.appearance = NSAppearance(named: .darkAqua)
    } else {
        NSApp.appearance = nil
    }
}
