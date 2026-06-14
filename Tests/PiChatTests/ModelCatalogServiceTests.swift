import Foundation
@testable import PIChat
import Testing

typealias CatalogURLProtocol = TestURLProtocol<ModelCatalogServiceTests>

@Suite(.serialized)
struct ModelCatalogServiceTests {
    @Test func fetchCatalogUsesSplitEndpointsWhenAvailable() async throws {
        let baseURL = URL(string: "http://mock-host/catalog-split")!
        let localURL = baseURL.appendingPathComponent("models/local")
        let remoteURL = baseURL.appendingPathComponent("models/remote")

        CatalogURLProtocol.reset()
        CatalogURLProtocol.enqueueJSON(url: localURL, body: #"{"data":[{"id":"local-a"},{"id":"local-b"}]}"#)
        CatalogURLProtocol.enqueueJSON(url: remoteURL, body: #"{"data":[{"id":"remote-a"}]}"#)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogURLProtocol.self]
        let service = ModelCatalogService(session: URLSession(configuration: config))

        let catalog = try await service.fetchCatalog(
            for: ProviderProfile(name: "Test", kind: .openAICompatible, baseURL: baseURL.absoluteString),
            authToken: nil
        )

        #expect(catalog.local == ["local-a", "local-b"])
        #expect(catalog.remote == ["remote-a"])
    }

    @Test func fetchCatalogFallsBackToCombinedEndpoint() async throws {
        let baseURL = URL(string: "http://mock-host/catalog-fallback")!
        let localURL = baseURL.appendingPathComponent("models/local")
        let remoteURL = baseURL.appendingPathComponent("models/remote")
        let combinedURL = baseURL.appendingPathComponent("v1/models")

        CatalogURLProtocol.reset()
        CatalogURLProtocol.enqueueJSON(url: localURL, body: "", status: 404)
        CatalogURLProtocol.enqueueJSON(url: remoteURL, body: "", status: 404)
        CatalogURLProtocol.enqueueJSON(url: combinedURL, body: #"{"data":[{"id":"fallback-model"}]}"#)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogURLProtocol.self]
        let service = ModelCatalogService(session: URLSession(configuration: config))

        let catalog = try await service.fetchCatalog(
            for: ProviderProfile(name: "Test", kind: .openAICompatible, baseURL: baseURL.absoluteString),
            authToken: nil
        )

        #expect(catalog.local.isEmpty)
        #expect(catalog.remote == ["fallback-model"])
    }

    @Test func fetchCatalogFallsBackToCombinedEndpointWithoutDuplicatingV1Path() async throws {
        let baseURL = URL(string: "http://mock-host/catalog-fallback/v1")!
        let localURL = baseURL.appendingPathComponent("models/local")
        let remoteURL = baseURL.appendingPathComponent("models/remote")
        let combinedURL = baseURL.appendingPathComponent("models")

        CatalogURLProtocol.reset()
        CatalogURLProtocol.enqueueJSON(url: localURL, body: "", status: 404)
        CatalogURLProtocol.enqueueJSON(url: remoteURL, body: "", status: 404)
        CatalogURLProtocol.enqueueJSON(url: combinedURL, body: #"{"data":[{"id":"fallback-model"}]}"#)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogURLProtocol.self]
        let service = ModelCatalogService(session: URLSession(configuration: config))

        let catalog = try await service.fetchCatalog(
            for: ProviderProfile(name: "Test", kind: .openAICompatible, baseURL: baseURL.absoluteString),
            authToken: nil
        )

        #expect(catalog.local.isEmpty)
        #expect(catalog.remote == ["fallback-model"])
    }

    @Test func fetchCatalogFallsBackToModelsForVersionedBasePath() async throws {
        let baseURL = URL(string: "http://mock-host/api/coding/paas/v4")!
        let localURL = baseURL.appendingPathComponent("models/local")
        let remoteURL = baseURL.appendingPathComponent("models/remote")
        let combinedURL = baseURL.appendingPathComponent("models")

        CatalogURLProtocol.reset()
        CatalogURLProtocol.enqueueJSON(url: localURL, body: "", status: 404)
        CatalogURLProtocol.enqueueJSON(url: remoteURL, body: "", status: 404)
        CatalogURLProtocol.enqueueJSON(url: combinedURL, body: #"{"data":[{"id":"glm-5.1"}]}"#)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogURLProtocol.self]
        let service = ModelCatalogService(session: URLSession(configuration: config))

        let catalog = try await service.fetchCatalog(
            for: ProviderProfile(name: "z.AI", kind: .openAICompatible, baseURL: baseURL.absoluteString),
            authToken: nil
        )

        #expect(catalog.remote == ["glm-5.1"])
    }

    @Test func fetchCatalogAddsAuthorizationHeaderWhenTokenPresent() async throws {
        let baseURL = URL(string: "http://mock-host/catalog-auth")!
        let localURL = baseURL.appendingPathComponent("models/local")
        let remoteURL = baseURL.appendingPathComponent("models/remote")

        CatalogURLProtocol.reset()
        CatalogURLProtocol.enqueueJSON(url: localURL, body: #"{"data":[{"id":"local-a"}]}"#)
        CatalogURLProtocol.enqueueJSON(url: remoteURL, body: #"{"data":[]}"#)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogURLProtocol.self]
        let service = ModelCatalogService(session: URLSession(configuration: config))

        _ = try await service.fetchCatalog(
            for: ProviderProfile(name: "Auth", kind: .openAICompatible, baseURL: baseURL.absoluteString),
            authToken: "secret-token"
        )

        #expect(CatalogURLProtocol.capturedHeader(for: localURL)?["Authorization"] == "Bearer secret-token")
        #expect(CatalogURLProtocol.capturedHeader(for: remoteURL)?["Authorization"] == "Bearer secret-token")
    }

    @Test func fetchCatalogParsesContextLengthFromModels() async throws {
        let baseURL = URL(string: "http://mock-host/catalog-ctx")!
        let localURL = baseURL.appendingPathComponent("models/local")
        let remoteURL = baseURL.appendingPathComponent("models/remote")

        CatalogURLProtocol.reset()
        CatalogURLProtocol.enqueueJSON(url: localURL, body: #"""
        {"data":[
            {"id":"local-no-ctx"},
            {"id":"local-4k","context_length":4096}
        ]}
        """#)
        CatalogURLProtocol.enqueueJSON(url: remoteURL, body: #"""
        {"data":[
            {"id":"grok-4.3","context_length":1000000},
            {"id":"claude-sonnet-4.6","context_length":200000}
        ]}
        """#)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogURLProtocol.self]
        let service = ModelCatalogService(session: URLSession(configuration: config))

        let catalog = try await service.fetchCatalog(
            for: ProviderProfile(name: "Ctx", kind: .openAICompatible, baseURL: baseURL.absoluteString),
            authToken: nil
        )

        #expect(catalog.contextLengths["local-4k"] == 4096)
        #expect(catalog.contextLengths["grok-4.3"] == 1_000_000)
        #expect(catalog.contextLengths["claude-sonnet-4.6"] == 200_000)
        #expect(catalog.contextLengths["local-no-ctx"] == nil)
        #expect(catalog.contextLength(for: "grok-4.3") == 1_000_000)
        #expect(catalog.contextLength(for: "unknown-model") == nil)
    }

    @Test func resolvedContextWindowPrefersCatalogOverHeuristic() {
        let catalog = ModelCatalog(
            local: [],
            remote: [],
            contextLengths: ["custom/model": 200_000]
        )
        // Catalog value wins over any heuristic
        #expect(catalog.resolvedContextWindow(for: "custom/model") == 200_000)
    }

    @Test func resolvedContextWindowFallsBackToHeuristicWhenCatalogMissing() {
        let catalog = ModelCatalog(local: [], remote: [], contextLengths: [:])
        // gpt-4-32k has a "32k" in the name, heuristic returns 32768
        #expect(catalog.resolvedContextWindow(for: "gpt-4-32k") == 32_768)
    }

    @Test func resolvedContextWindowFallsBackTo32kWhenBothMissing() {
        let catalog = ModelCatalog(local: [], remote: [], contextLengths: [:])
        // unknown model with no catalog entry → 32K default
        #expect(catalog.resolvedContextWindow(for: "totally-unknown-xyz") == 32_768)
    }
}
