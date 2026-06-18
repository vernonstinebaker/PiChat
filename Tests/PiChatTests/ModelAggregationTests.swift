import Foundation
@testable import PiChat
import Testing

typealias AggregationURLProtocol = TestURLProtocol<ModelAggregationTests>

@Suite(.serialized)
struct ModelAggregationTests {
    // MARK: - Multi-provider aggregation

    func enqueueCatalogResponse(url: URL, body: String, status: Int = 200) {
        let response = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        AggregationURLProtocol.enqueue(response, Data(body.utf8))
    }

    @Test func `aggregates models from multiple providers`() async throws {
        let proxyURL = try #require(URL(string: "http://mock-host/proxy"))
        let xiaomiURL = try #require(URL(string: "http://mock-host/xiaomi"))

        AggregationURLProtocol.reset()
        enqueueCatalogResponse(
            url: proxyURL.appendingPathComponent("models/local"),
            body: #"{"data":[{"id":"lmstudio-community/GLM-4.7-Flash-MLX-6bit"},{"id":"mlx-community/Qwen3-8B"}]}"#
        )
        enqueueCatalogResponse(
            url: proxyURL.appendingPathComponent("models/remote"),
            body: #"{"data":[{"id":"openai/gpt-4o"},{"id":"anthropic/claude-sonnet-4.6"}]}"#
        )
        enqueueCatalogResponse(
            url: xiaomiURL.appendingPathComponent("v1/models"),
            body: #"{"data":[{"id":"mimo-v2.5"},{"id":"mimo-v2.5-pro"}]}"#
        )

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AggregationURLProtocol.self]
        let service = ModelCatalogService(session: URLSession(configuration: config))

        let proxyProfile = ProviderProfile(
            name: "Local Proxy",
            kind: .openAICompatible,
            baseURL: proxyURL.absoluteString
        )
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

    @Test func `aggregates across providers when one fails`() async throws {
        let proxyURL = try #require(URL(string: "http://mock-host/proxy2"))
        let brokenURL = try #require(URL(string: "http://mock-host/broken"))

        AggregationURLProtocol.reset()
        enqueueCatalogResponse(url: proxyURL.appendingPathComponent("v1/models"), body: #"{"data":[{"id":"phi-4"}]}"#)
        enqueueCatalogResponse(url: brokenURL.appendingPathComponent("v1/models"), body: "", status: 500)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AggregationURLProtocol.self]
        let service = ModelCatalogService(session: URLSession(configuration: config))

        let proxyProfile = ProviderProfile(name: "Proxy", kind: .openAICompatible, baseURL: proxyURL.absoluteString)
        let brokenProfile = ProviderProfile(name: "Broken", kind: .openAICompatible, baseURL: brokenURL.absoluteString)

        let proxyCatalog = try await service.fetchCatalog(for: proxyProfile, authToken: nil)
        let brokenResult: Result<ModelCatalog, Error>
        do {
            brokenResult = try await .success(service.fetchCatalog(for: brokenProfile, authToken: nil))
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

    @Test func `model catalog fallback classifies as remote`() async throws {
        let baseURL = try #require(URL(string: "http://mock-host/fallback-remote"))

        AggregationURLProtocol.reset()
        enqueueCatalogResponse(
            url: baseURL.appendingPathComponent("v1/models"),
            body: #"{"data":[{"id":"external-model"}]}"#
        )

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AggregationURLProtocol.self]
        let service = ModelCatalogService(session: URLSession(configuration: config))

        let catalog = try await service.fetchCatalog(
            for: ProviderProfile(name: "External", kind: .openAICompatible, baseURL: baseURL.absoluteString),
            authToken: nil
        )

        #expect(catalog.local.isEmpty)
        #expect(catalog.remote == ["external-model"])
    }
}
