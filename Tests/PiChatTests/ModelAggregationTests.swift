import Foundation
@testable import PIChat
import Testing

@Suite(.serialized)
struct ModelAggregationTests {

    // MARK: - Multi-provider aggregation

    @Test func aggregatesModelsFromMultipleProviders() async throws {
        let proxyURL = URL(string: "http://mock-host/proxy")!
        let xiaomiURL = URL(string: "http://mock-host/xiaomi")!

        AggregationMockURLProtocol.handlers = [
            proxyURL.appendingPathComponent("models/local").absoluteString: { (_: URLRequest) -> (Int, Data) in
                (200, #"{"data":[{"id":"lmstudio-community/GLM-4.7-Flash-MLX-6bit"},{"id":"mlx-community/Qwen3-8B"}]}"#.data(using: .utf8)!)
            },
            proxyURL.appendingPathComponent("models/remote").absoluteString: { (_: URLRequest) -> (Int, Data) in
                (200, #"{"data":[{"id":"openai/gpt-4o"},{"id":"anthropic/claude-sonnet-4.6"}]}"#.data(using: .utf8)!)
            },
            xiaomiURL.appendingPathComponent("v1/models").absoluteString: { (_: URLRequest) -> (Int, Data) in
                (200, #"{"data":[{"id":"mimo-v2.5"},{"id":"mimo-v2.5-pro"}]}"#.data(using: .utf8)!)
            }
        ]

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AggregationMockURLProtocol.self]
        let service = ModelCatalogService(session: URLSession(configuration: config))

        let proxyProfile = ProviderProfile(name: "Local Proxy", kind: .openAICompatible, baseURL: proxyURL.absoluteString)
        let xiaomiProfile = ProviderProfile(name: "XiaoMi", kind: .openAICompatible, baseURL: xiaomiURL.absoluteString)

        let proxyCatalog = try await service.fetchCatalog(for: proxyProfile, authToken: nil)
        let xiaomiCatalog = try await service.fetchCatalog(for: xiaomiProfile, authToken: nil)

        // Local proxy returns split endpoints
        #expect(proxyCatalog.local == ["lmstudio-community/GLM-4.7-Flash-MLX-6bit", "mlx-community/Qwen3-8B"])
        #expect(proxyCatalog.remote == ["openai/gpt-4o", "anthropic/claude-sonnet-4.6"])

        // XiaoMi falls back to combined endpoint
        #expect(xiaomiCatalog.local.isEmpty)
        #expect(xiaomiCatalog.remote == ["mimo-v2.5", "mimo-v2.5-pro"])

        // Aggregate: local from all providers
        let allLocal = proxyCatalog.local + xiaomiCatalog.local
        #expect(allLocal == ["lmstudio-community/GLM-4.7-Flash-MLX-6bit", "mlx-community/Qwen3-8B"])

        // Aggregate: remote from all providers
        let allRemote = proxyCatalog.remote + xiaomiCatalog.remote
        #expect(allRemote == ["openai/gpt-4o", "anthropic/claude-sonnet-4.6", "mimo-v2.5", "mimo-v2.5-pro"])

        // Verify model IDs are NOT prefixed with provider names
        #expect(allRemote.contains("mimo-v2.5"))
        #expect(allRemote.contains("openai/gpt-4o"))
        #expect(!allRemote.contains("XiaoMi/mimo-v2.5"))
        #expect(!allRemote.contains("Local Proxy/openai/gpt-4o"))
    }

    @Test func aggregatesAcrossProvidersWhenOneFails() async throws {
        let proxyURL = URL(string: "http://mock-host/proxy2")!
        let brokenURL = URL(string: "http://mock-host/broken")!

        AggregationMockURLProtocol.handlers = [
            proxyURL.appendingPathComponent("v1/models").absoluteString: { (_: URLRequest) -> (Int, Data) in
                (200, #"{"data":[{"id":"phi-4"}]}"#.data(using: .utf8)!)
            },
            brokenURL.appendingPathComponent("v1/models").absoluteString: { (_: URLRequest) -> (Int, Data) in
                (500, Data())
            }
        ]

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AggregationMockURLProtocol.self]
        let service = ModelCatalogService(session: URLSession(configuration: config))

        let proxyProfile = ProviderProfile(name: "Proxy", kind: .openAICompatible, baseURL: proxyURL.absoluteString)
        let brokenProfile = ProviderProfile(name: "Broken", kind: .openAICompatible, baseURL: brokenURL.absoluteString)

        let proxyCatalog = try await service.fetchCatalog(for: proxyProfile, authToken: nil)
        let brokenResult: Result<ModelCatalog, Error>
        do {
            brokenResult = .success(try await service.fetchCatalog(for: brokenProfile, authToken: nil))
        } catch {
            brokenResult = .failure(error)
        }

        #expect(proxyCatalog.remote == ["phi-4"])
        #expect(throws: (any Error).self) {
            try brokenResult.get()
        }

        // Graceful degradation: still have proxy models even if one provider fails
        let allModels = proxyCatalog.remote
        #expect(!allModels.isEmpty)
    }

    @Test func modelCatalogFallbackClassifiesAsRemote() async throws {
        let baseURL = URL(string: "http://mock-host/fallback-remote")!

        AggregationMockURLProtocol.handlers = [
            baseURL.appendingPathComponent("v1/models").absoluteString: { (_: URLRequest) -> (Int, Data) in
                (200, #"{"data":[{"id":"external-model"}]}"#.data(using: .utf8)!)
            }
        ]

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AggregationMockURLProtocol.self]
        let service = ModelCatalogService(session: URLSession(configuration: config))

        let catalog = try await service.fetchCatalog(
            for: ProviderProfile(name: "External", kind: .openAICompatible, baseURL: baseURL.absoluteString),
            authToken: nil
        )

        #expect(catalog.local.isEmpty)
        #expect(catalog.remote == ["external-model"])
    }
}

// MARK: - Mock URL Protocol

private final class AggregationMockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handlers: [String: (URLRequest) -> (Int, Data)] = [:]
    private static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let key = request.url!.absoluteString
        let (status, data) = Self.lock.withLock { Self.handlers[key]?(request) ?? (404, Data()) }
        let http = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
