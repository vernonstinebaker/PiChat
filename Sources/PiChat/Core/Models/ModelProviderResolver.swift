import Foundation

/// Resolves which provider profile should serve a model ID.
///
/// Catalogs frequently overlap: the same model ID can be served by several
/// profiles (e.g. two endpoints on one host). A profile that lists the model
/// as **local** always beats one that only lists it as remote, so picking a
/// machine-local model never silently re-routes to a LAN/cloud endpoint.
/// Among local listings the current selection still wins collisions; otherwise
/// a loopback host is preferred. An explicit `preferredProviderID` (the group
/// the user clicked) wins when that profile actually serves the model.
public enum ModelProviderResolver {
    public static func resolve(
        modelID: String,
        profiles: [ProviderProfile],
        catalogs: [String: ModelCatalog],
        currentProviderID: String?,
        preferredProviderID: String? = nil
    ) -> String? {
        if let preferredProviderID, serves(modelID, on: preferredProviderID, catalogs: catalogs) {
            return preferredProviderID
        }

        let localOwners = profiles.filter { servesLocally(modelID, on: $0.id, catalogs: catalogs) }
        if !localOwners.isEmpty {
            if let currentProviderID, localOwners.contains(where: { $0.id == currentProviderID }) {
                return currentProviderID
            }
            if let loopback = localOwners.first(where: { isLoopbackBaseURL($0.baseURL) }) {
                return loopback.id
            }
            return localOwners.first?.id
        }

        if let currentProviderID, serves(modelID, on: currentProviderID, catalogs: catalogs) {
            return currentProviderID
        }
        return profiles.first(where: {
            $0.id != currentProviderID && serves(modelID, on: $0.id, catalogs: catalogs)
        })?.id
    }

    /// Profile ID serving `modelID` for row annotations; nil when unknown.
    public static func owner(
        of modelID: String,
        profiles: [ProviderProfile],
        catalogs: [String: ModelCatalog]
    ) -> String? {
        resolve(
            modelID: modelID,
            profiles: profiles,
            catalogs: catalogs,
            currentProviderID: nil
        )
    }

    private static func serves(
        _ modelID: String,
        on profileID: String,
        catalogs: [String: ModelCatalog]
    ) -> Bool {
        guard let catalog = catalogs[profileID] else { return false }
        return catalog.local.contains(modelID) || catalog.remote.contains(modelID)
    }

    private static func servesLocally(
        _ modelID: String,
        on profileID: String,
        catalogs: [String: ModelCatalog]
    ) -> Bool {
        catalogs[profileID]?.local.contains(modelID) == true
    }

    private static func isLoopbackBaseURL(_ baseURL: String) -> Bool {
        guard let host = URL(string: baseURL)?.host?.lowercased() else { return false }
        return host == "localhost"
            || host == "127.0.0.1"
            || host.hasPrefix("127.")
            || host == "::1"
            || host == "0.0.0.0"
    }
}
