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

    public func sorted(_ models: [String]) -> [String] {
        models.sorted {
            let lhs = isFavorite($0)
            let rhs = isFavorite($1)
            if lhs != rhs {
                return lhs && !rhs
            }
            let lhsName = shortName($0)
            let rhsName = shortName($1)
            let cmp = lhsName.localizedStandardCompare(rhsName)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    private func shortName(_ id: String) -> String {
        id.components(separatedBy: "/").last ?? id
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
