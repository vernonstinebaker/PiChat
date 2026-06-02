import Foundation
@testable import PIChat
import Testing

@Suite(.serialized)
struct ModelCatalogServiceTests {
    @Test func fetchCatalogUsesSplitEndpointsWhenAvailable() async throws {
        let baseURL = URL(string: "http://mock-host/catalog-split")!
        let localURL = baseURL.appendingPathComponent("models/local").absoluteString
        let remoteURL = baseURL.appendingPathComponent("models/remote").absoluteString
        ModelCatalogURLProtocol.responses = [
            localURL: .success(#"{"data":[{"id":"local-a"},{"id":"local-b"}]}"#),
            remoteURL: .success(#"{"data":[{"id":"remote-a"}]}"#)
        ]
        ModelCatalogURLProtocol.capturedHeaders = [:]

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ModelCatalogURLProtocol.self]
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
        let localURL = baseURL.appendingPathComponent("models/local").absoluteString
        let remoteURL = baseURL.appendingPathComponent("models/remote").absoluteString
        let combinedURL = baseURL.appendingPathComponent("v1/models").absoluteString
        ModelCatalogURLProtocol.responses = [
            localURL: .failure(404),
            remoteURL: .failure(404),
            combinedURL: .success(#"{"data":[{"id":"fallback-model"}]}"#)
        ]

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ModelCatalogURLProtocol.self]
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
        let localURL = baseURL.appendingPathComponent("models/local").absoluteString
        let remoteURL = baseURL.appendingPathComponent("models/remote").absoluteString
        let combinedURL = baseURL.appendingPathComponent("models").absoluteString
        ModelCatalogURLProtocol.responses = [
            localURL: .failure(404),
            remoteURL: .failure(404),
            combinedURL: .success(#"{"data":[{"id":"fallback-model"}]}"#)
        ]

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ModelCatalogURLProtocol.self]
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
        let localURL = baseURL.appendingPathComponent("models/local").absoluteString
        let remoteURL = baseURL.appendingPathComponent("models/remote").absoluteString
        ModelCatalogURLProtocol.responses = [
            localURL: .success(#"{"data":[{"id":"local-a"}]}"#),
            remoteURL: .success(#"{"data":[]}"#)
        ]
        ModelCatalogURLProtocol.capturedHeaders = [:]

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ModelCatalogURLProtocol.self]
        let service = ModelCatalogService(session: URLSession(configuration: config))

        _ = try await service.fetchCatalog(
            for: ProviderProfile(name: "Auth", kind: .openAICompatible, baseURL: baseURL.absoluteString),
            authToken: "secret-token"
        )

        #expect(ModelCatalogURLProtocol.capturedHeaders[localURL]?["Authorization"] == "Bearer secret-token")
        #expect(ModelCatalogURLProtocol.capturedHeaders[remoteURL]?["Authorization"] == "Bearer secret-token")
    }
}

private final class ModelCatalogURLProtocol: URLProtocol {
    enum Response {
        case success(String)
        case failure(Int)
    }

    nonisolated(unsafe) static var responses: [String: Response] = [:]
    nonisolated(unsafe) static var capturedHeaders: [String: [String: String]] = [:]
    private static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let key = request.url!.absoluteString
        let response: Response = Self.lock.withLock {
            Self.capturedHeaders[key] = request.allHTTPHeaderFields ?? [:]
            return Self.responses[key] ?? .failure(404)
        }

        switch response {
        case let .success(body):
            let http = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        case let .failure(statusCode):
            let http = HTTPURLResponse(
                url: request.url!,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data())
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}
