import PiChat
import SwiftUI

extension ModelPickerView {
    /// Order-preserving filter for local models. Sorts only when searching.
    func filteredLocalModels(from models: [String]) -> [String] {
        if searchText.isEmpty {
            return models
        }
        return models
            .filter { $0.localizedCaseInsensitiveContains(searchText) }
            .sorted { shortModelName($0).localizedStandardCompare(shortModelName($1)) == .orderedAscending }
    }

    func filteredLocalGroups() -> [ProviderModelGroup] {
        localGroups.compactMap { group in
            let models = filteredLocalModels(from: group.models)
            return models.isEmpty ? nil : ProviderModelGroup(
                providerName: group.providerName,
                providerID: group.providerID,
                models: models
            )
        }
    }

    func reorderLocalModels(in group: ProviderModelGroup, from: IndexSet, to: Int) {
        var reordered = group.models
        reordered.move(fromOffsets: from, toOffset: to)

        let groupModelIDs = Set(group.models)
        let existingOrder = modelPreferences.orderedLocalModels(localModels)
        let insertionIndex = existingOrder.firstIndex { groupModelIDs.contains($0) } ?? existingOrder.count
        var preferredOrder = existingOrder.filter { !groupModelIDs.contains($0) }
        preferredOrder.insert(contentsOf: reordered, at: min(insertionIndex, preferredOrder.count))
        modelPreferences.setLocalOrder(preferredOrder)
        rebuildLists()
    }

    /// Always sorts alphabetically — used for remote groups and favorites.
    func filteredModels(from models: [String]) -> [String] {
        let filtered = searchText.isEmpty ? models : models.filter { $0.localizedCaseInsensitiveContains(searchText) }
        return filtered.sorted { shortModelName($0).localizedStandardCompare(shortModelName($1)) == .orderedAscending }
    }

    func filteredRemoteGroups() -> [ProviderModelGroup] {
        if searchText.isEmpty {
            return remoteGroups
        }
        return remoteGroups.compactMap { group in
            let filtered = group.models.filter { $0.localizedCaseInsensitiveContains(searchText) }
                .sorted { shortModelName($0).localizedStandardCompare(shortModelName($1)) == .orderedAscending }
            return filtered.isEmpty ? nil : ProviderModelGroup(
                providerName: group.providerName,
                providerID: group.providerID,
                models: filtered
            )
        }
    }

    func shortModelName(_ id: String) -> String {
        id.components(separatedBy: "/").last ?? id
    }

    func loadModels() async {
        if catalogs.isEmpty, !cachedCatalogs.isEmpty {
            catalogs = cachedCatalogs
        }
        rebuildLists()

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        var lastError: Error?

        for profile in providerProfiles {
            let token = authTokenProvider(profile.id)
            do {
                let catalog = try await ModelCatalogService().fetchCatalog(
                    for: profile,
                    authToken: token
                )
                catalogs[profile.id] = catalog
                rebuildLists()
                onCatalogsUpdated?(catalogs)
            } catch {
                lastError = error
            }
        }

        if !hasDisplayedModels, let lastError {
            errorMessage = lastError.localizedDescription
        }

        let allRemote = remoteGroups.flatMap(\.models)
        if !modelName.isEmpty, allRemote.contains(modelName), !localModels.contains(modelName) {
            showLocal = false
        }
    }

    func rebuildLists() {
        let snapshot = ModelCatalogAggregator.aggregate(
            profiles: providerProfiles,
            catalogs: catalogs
        )
        localModels = modelPreferences.orderedLocalModels(snapshot.local)
        localGroups = snapshot.localGroups.map { group in
            ProviderModelGroup(
                providerName: group.providerName,
                providerID: group.providerID,
                models: modelPreferences.orderedLocalModels(group.models)
            )
        }
        remoteGroups = snapshot.remoteGroups
    }
}
