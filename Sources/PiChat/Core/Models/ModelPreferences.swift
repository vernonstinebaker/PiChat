import Foundation

@MainActor
@Observable
public final class ModelPreferences {
    private let defaultsKey = "pichat_favorite_models"
    private(set) var favoriteModelIDs: Set<String> = []

    public init() {
        load()
    }

    public func toggleFavorite(modelID: String) {
        if favoriteModelIDs.contains(modelID) {
            favoriteModelIDs.remove(modelID)
        } else {
            favoriteModelIDs.insert(modelID)
        }
        save()
    }

    public func isFavorite(_ modelID: String) -> Bool {
        favoriteModelIDs.contains(modelID)
    }

    private func save() {
        UserDefaults.standard.set(Array(favoriteModelIDs), forKey: defaultsKey)
    }

    private func load() {
        if let ids = UserDefaults.standard.array(forKey: defaultsKey) as? [String] {
            favoriteModelIDs = Set(ids)
        }
    }
}
