import Foundation

@MainActor
@Observable
public final class ModelPreferences {
    private let favoritesKey = "pichat_favorite_models"
    private let orderKey = "pichat_local_model_order"

    private(set) var favoriteModelIDs: Set<String> = []
    private(set) var localModelOrder: [String] = []

    public init() {
        load()
    }

    public func toggleFavorite(modelID: String) {
        if favoriteModelIDs.contains(modelID) {
            favoriteModelIDs.remove(modelID)
        } else {
            favoriteModelIDs.insert(modelID)
        }
        saveFavorites()
    }

    public func isFavorite(_ modelID: String) -> Bool {
        favoriteModelIDs.contains(modelID)
    }

    /// Returns `available` models sorted by the persisted user order.
    /// Models not yet in the order list appear at the end, sorted alphabetically.
    public func orderedLocalModels(_ available: [String]) -> [String] {
        let orderMap = Dictionary(uniqueKeysWithValues: localModelOrder.enumerated().map { ($1, $0) })
        return available.sorted {
            let a = orderMap[$0] ?? Int.max
            let b = orderMap[$1] ?? Int.max
            return a == b ? $0 < $1 : a < b
        }
    }

    public func setLocalOrder(_ ids: [String]) {
        localModelOrder = ids
        saveOrder()
    }

    private func saveFavorites() {
        UserDefaults.standard.set(Array(favoriteModelIDs), forKey: favoritesKey)
    }

    private func saveOrder() {
        UserDefaults.standard.set(localModelOrder, forKey: orderKey)
    }

    private func load() {
        if let ids = UserDefaults.standard.array(forKey: favoritesKey) as? [String] {
            favoriteModelIDs = Set(ids)
        }
        if let order = UserDefaults.standard.array(forKey: orderKey) as? [String] {
            localModelOrder = order
        }
    }
}
