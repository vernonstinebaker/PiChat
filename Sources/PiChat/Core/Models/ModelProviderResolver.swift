import Foundation

/// Resolves which provider profile should serve a model ID.
///
/// Catalogs frequently overlap: the same model ID can be served by several
/// profiles (e.g. two endpoints on one host). The current selection always
/// wins such collisions so picking an ambiguous model never silently
/// re-routes traffic to a different endpoint.
public enum ModelProviderResolver {
    public static func resolve(
        modelID: String,
        profiles: [ProviderProfile],
        catalogs: [String: ModelCatalog],
        currentProviderID: String?
    ) -> String? {
        if
            let currentProviderID,
            let currentCatalog = catalogs[currentProviderID],
            currentCatalog.local.contains(modelID) || currentCatalog.remote.contains(modelID)
        {
            return currentProviderID
        }
        return profiles.first(where: { profile in
            guard profile.id != currentProviderID, let catalog = catalogs[profile.id] else { return false }
            return catalog.local.contains(modelID) || catalog.remote.contains(modelID)
        })?.id
    }

    /// Profile ID serving `modelID` for row annotations; nil when unknown.
    public static func owner(
        of modelID: String,
        profiles: [ProviderProfile],
        catalogs: [String: ModelCatalog]
    ) -> String? {
        profiles.first(where: { profile in
            guard let catalog = catalogs[profile.id] else { return false }
            return catalog.local.contains(modelID) || catalog.remote.contains(modelID)
        })?.id
    }
}
