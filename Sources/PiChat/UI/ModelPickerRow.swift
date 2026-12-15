import PiChat
import SwiftUI

struct ModelPickerProviderHeader: View {
    let name: String
    let count: Int
    let isCollapsed: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack {
                Text(name)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Spacer()
                countBadge
                Image(systemName: "chevron.right")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var countBadge: some View {
        Text("\(count)")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(.ultraThinMaterial, in: .capsule)
    }
}

struct ModelPickerRow: View {
    let model: String
    let isLocal: Bool
    let preferredProviderID: String?
    let modelName: String
    let providerProfiles: [ProviderProfile]
    let catalogs: [String: ModelCatalog]
    let currentProviderID: String
    let modelPreferences: ModelPreferences
    let onSelect: (String?) -> Void

    var body: some View {
        Button(action: select) {
            rowContent
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            favoriteSwipeButton
        }
    }

    private var rowContent: some View {
        HStack(spacing: 12) {
            sourceIcon
            nameStack
            Spacer()
            ownerBadge
            favoriteIcon
            currentCheckmark
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private var sourceIcon: some View {
        Image(systemName: isLocal ? "cpu" : "cloud")
            .font(.caption)
            .foregroundStyle(isLocal ? .blue : .purple)
            .frame(width: 28, height: 28)
            .background {
                (isLocal ? Color.blue : Color.purple)
                    .opacity(0.1)
                    .clipShape(.circle)
            }
    }

    private var nameStack: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(shortModelName(model))
                .font(.subheadline)
                .foregroundStyle(.primary)
            Text(model)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var ownerBadge: some View {
        if let ownerName = ownerProfileName(for: model), ownerName != currentProviderName {
            Text(ownerName)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary, in: .capsule)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var favoriteIcon: some View {
        if modelPreferences.isFavorite(model) {
            Image(systemName: "star.fill")
                .font(.caption)
                .foregroundStyle(.yellow)
        }
    }

    @ViewBuilder
    private var currentCheckmark: some View {
        if model == modelName {
            Image(systemName: "checkmark")
                .foregroundStyle(Color.accentColor)
        }
    }

    private var favoriteSwipeButton: some View {
        Button {
            modelPreferences.toggleFavorite(modelID: model)
        } label: {
            Label(
                modelPreferences.isFavorite(model) ? "Unfavorite" : "Favorite",
                systemImage: modelPreferences.isFavorite(model) ? "star.slash" : "star.fill"
            )
        }
        .tint(.yellow)
    }

    private var currentProviderName: String? {
        providerProfiles.first(where: { $0.id == currentProviderID })?.name
    }

    private func ownerProfileName(for model: String) -> String? {
        guard
            let ownerID = ModelProviderResolver.owner(
                of: model,
                profiles: providerProfiles,
                catalogs: catalogs
            ) else { return nil }
        return providerProfiles.first(where: { $0.id == ownerID })?.name
    }

    private func select() {
        let resolvedID = ModelProviderResolver.resolve(
            modelID: model,
            profiles: providerProfiles,
            catalogs: catalogs,
            currentProviderID: currentProviderID,
            preferredProviderID: preferredProviderID
        )
        onSelect(resolvedID)
    }

    private func shortModelName(_ id: String) -> String {
        id.components(separatedBy: "/").last ?? id
    }
}
