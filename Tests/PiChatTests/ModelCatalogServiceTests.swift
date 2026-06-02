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
}
