import Foundation

public struct ProviderModelGroup: Equatable, Sendable, Identifiable {
    public let providerName: String
    public let providerID: String
    public let models: [String]

    public var id: String {
        providerID
    }

    public init(providerName: String, providerID: String, models: [String]) {
        self.providerName = providerName
        self.providerID = providerID
        self.models = models
    }
}

public struct ModelCatalogSnapshot: Equatable, Sendable {
    public var local: [String]
    public var localGroups: [ProviderModelGroup]
    public var remoteGroups: [ProviderModelGroup]

    public init(
        local: [String] = [],
        localGroups: [ProviderModelGroup] = [],
        remoteGroups: [ProviderModelGroup] = []
    ) {
        self.local = local
        self.localGroups = localGroups
        self.remoteGroups = remoteGroups
    }
}

/// Flattens per-profile catalogs into the lists the model picker displays.
///
/// Missing catalog keys are skipped so a partial cache (one profile loaded,
/// others still in flight) does not invent empty local lists for those
/// profiles — it just omits them until they arrive.
public enum ModelCatalogAggregator {
    public static func aggregate(
        profiles: [ProviderProfile],
        catalogs: [String: ModelCatalog]
    ) -> ModelCatalogSnapshot {
        var seenLocal = Set<String>()
        var local: [String] = []
        var localGroups: [ProviderModelGroup] = []
        var remoteGroups: [ProviderModelGroup] = []

        for profile in profiles {
            guard let catalog = catalogs[profile.id] else { continue }
            if !catalog.local.isEmpty {
                localGroups.append(ProviderModelGroup(
                    providerName: profile.name,
                    providerID: profile.id,
                    models: catalog.local
                ))
            }
            for modelID in catalog.local where seenLocal.insert(modelID).inserted {
                local.append(modelID)
            }
            if !catalog.remote.isEmpty {
                remoteGroups.append(ProviderModelGroup(
                    providerName: profile.name,
                    providerID: profile.id,
                    models: catalog.remote.sorted {
                        shortModelName($0).localizedStandardCompare(shortModelName($1)) == .orderedAscending
                    }
                ))
            }
        }

        return ModelCatalogSnapshot(
            local: local,
            localGroups: localGroups,
            remoteGroups: remoteGroups
        )
    }

    private static func shortModelName(_ id: String) -> String {
        id.components(separatedBy: "/").last ?? id
    }
}
