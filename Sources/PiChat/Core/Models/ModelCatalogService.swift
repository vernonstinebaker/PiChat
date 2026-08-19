import Foundation

public struct ModelCatalog: Equatable, Sendable {
    public var local: [String]
    public var remote: [String]
    public var contextLengths: [String: Int]

    public init(
        local: [String] = [],
        remote: [String] = [],
        contextLengths: [String: Int] = [:]
    ) {
        self.local = local
        self.remote = remote
        self.contextLengths = contextLengths
    }

    public func contextLength(for modelID: String) -> Int? {
        contextLengths[modelID]
    }

    public func resolvedContextWindow(for modelID: String) -> Int {
        if let fromCatalog = contextLengths[modelID] {
            return fromCatalog
        }
        if let fromHeuristic = ModelFormatConfig.detect(for: modelID).contextWindow {
            return fromHeuristic
        }
        return 32768
    }
}

public struct ModelCatalogService: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetchCatalog(
        for profile: ProviderProfile,
        authToken: String?
    ) async throws -> ModelCatalog {
        async let localTask: [ModelEntry]? = try? await fetchModels(
            baseURL: profile.baseURL,
            path: "/models/local",
            authToken: authToken
        )
        async let remoteTask: [ModelEntry]? = try? await fetchModels(
            baseURL: profile.baseURL,
            path: "/models/remote",
            authToken: authToken
        )
        let local = await localTask
        let remote = await remoteTask

        if local != nil || remote != nil {
            let localEntries = local ?? []
            let remoteEntries = remote ?? []
            if !localEntries.isEmpty || !remoteEntries.isEmpty {
                return makeCatalog(local: localEntries, remote: remoteEntries)
            }
        }

        let combinedPath = combinedModelsPath(for: profile.baseURL)
        let combined = try await fetchModels(baseURL: profile.baseURL, path: combinedPath, authToken: authToken)
        return makeCatalog(local: [], remote: combined)
    }

    private func makeCatalog(local: [ModelEntry], remote: [ModelEntry]) -> ModelCatalog {
        var catalog = ModelCatalog(
            local: local.map(\.id),
            remote: remote.map(\.id)
        )
        for entry in local + remote {
            if let ctx = entry.contextLength {
                catalog.contextLengths[entry.id] = ctx
            }
        }
        return catalog
    }

    public static func decodeCatalog(from data: Data) throws -> ModelCatalog {
        let decoded = try JSONDecoder().decode(ModelsListResponse.self, from: data)
        let entries = (decoded.data ?? decoded.models ?? []).map {
            ModelEntry(id: $0.id, contextLength: $0.contextLength)
        }
        return ModelCatalogService().makeCatalog(local: [], remote: entries)
    }

    private func combinedModelsPath(for baseURL: String) -> String {
        guard let url = URL(string: baseURL) else {
            return "/v1/models"
        }

        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if path.isEmpty {
            return "/v1/models"
        }

        if path.split(separator: "/").last?.range(of: #"^v\d+$"#, options: .regularExpression) != nil {
            return "/models"
        }

        return "/v1/models"
    }

    private func fetchModels(
        baseURL: String,
        path: String,
        authToken: String?
    ) async throws -> [ModelEntry] {
        guard let baseURL = URL(string: baseURL) else {
            throw URLError(.badURL)
        }

        let trimmedPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let url = baseURL.appendingPathComponent(trimmedPath)
        guard url.scheme != nil else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let authToken, !authToken.isEmpty {
            request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200 ... 299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let decoded = try JSONDecoder().decode(ModelsListResponse.self, from: data)
        return (decoded.data ?? decoded.models ?? []).map { ModelEntry(id: $0.id, contextLength: $0.contextLength) }
    }
}

struct ModelEntry: Equatable {
    let id: String
    let contextLength: Int?
}

private struct ModelsListResponse: Decodable {
    var data: [ModelsListItem]?
    var models: [ModelsListItem]?
}

private struct ModelsListItem: Decodable {
    var id: String
    var contextLength: Int?

    private enum CodingKeys: String, CodingKey {
        case id
        case contextLength = "context_length"
    }
}
