import Foundation

public struct ModelCatalog: Equatable, Sendable {
    public var local: [String]
    public var remote: [String]

    public init(local: [String] = [], remote: [String] = []) {
        self.local = local
        self.remote = remote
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
        let local: [String]?
        let remote: [String]?

        do {
            local = try await fetchModels(baseURL: profile.baseURL, path: "/models/local", authToken: authToken)
        } catch {
            local = nil
        }

        do {
            remote = try await fetchModels(baseURL: profile.baseURL, path: "/models/remote", authToken: authToken)
        } catch {
            remote = nil
        }

        if let local, let remote, !local.isEmpty || !remote.isEmpty {
            return ModelCatalog(local: local, remote: remote)
        }

        let combinedPath = combinedModelsPath(for: profile.baseURL)
        let combined = try await fetchModels(baseURL: profile.baseURL, path: combinedPath, authToken: authToken)
        return ModelCatalog(local: [], remote: combined)
    }

    private func combinedModelsPath(for baseURL: String) -> String {
        guard let url = URL(string: baseURL) else {
            return "/v1/models"
        }

        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if path.hasSuffix("v1") {
            return "/models"
        }

        return "/v1/models"
    }

    private func fetchModels(
        baseURL: String,
        path: String,
        authToken: String?
    ) async throws -> [String] {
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

        struct ModelResponse: Decodable {
            var data: [ModelItem]?
            var models: [ModelItem]?
        }

        struct ModelItem: Decodable {
            var id: String
        }

        let decoded = try JSONDecoder().decode(ModelResponse.self, from: data)
        return (decoded.data ?? decoded.models ?? []).map(\.id)
    }
}
