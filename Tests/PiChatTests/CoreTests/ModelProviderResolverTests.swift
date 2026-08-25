import Foundation
@testable import PiChat
import Testing

struct ModelProviderResolverTests {
    private func profile(_ name: String, _ id: String, baseURL: String) -> ProviderProfile {
        ProviderProfile(id: id, name: name, kind: .openAICompatible, baseURL: baseURL)
    }

    private func catalog(local: [String] = [], remote: [String] = []) -> ModelCatalog {
        ModelCatalog(local: local, remote: remote)
    }

    @Test func `current provider wins ambiguous model collisions`() {
        let spark = profile("DGX Spark", "spark", baseURL: "http://192.168.0.87:8000/v1")
        let deepseek = profile("Spark - DeepSeek v4", "deepseek", baseURL: "http://192.168.0.87:8888/v1")
        let catalogs = [
            "spark": catalog(local: ["deepseek-v4-flash-0731"]),
            "deepseek": catalog(local: ["deepseek-v4-flash-0731"])
        ]

        let resolved = ModelProviderResolver.resolve(
            modelID: "deepseek-v4-flash-0731",
            profiles: [spark, deepseek],
            catalogs: catalogs,
            currentProviderID: "spark"
        )

        #expect(resolved == "spark")
    }

    @Test func `falls back to first other profile serving the model`() {
        let spark = profile("DGX Spark", "spark", baseURL: "http://192.168.0.87:8000/v1")
        let deepseek = profile("Spark - DeepSeek v4", "deepseek", baseURL: "http://192.168.0.87:8888/v1")
        let catalogs = [
            "spark": catalog(),
            "deepseek": catalog(local: ["deepseek-v4-flash-0731"])
        ]

        let resolved = ModelProviderResolver.resolve(
            modelID: "deepseek-v4-flash-0731",
            profiles: [spark, deepseek],
            catalogs: catalogs,
            currentProviderID: "spark"
        )

        #expect(resolved == "deepseek")
    }

    @Test func `unknown model resolves to nil`() {
        let spark = profile("DGX Spark", "spark", baseURL: "http://192.168.0.87:8000/v1")
        let resolved = ModelProviderResolver.resolve(
            modelID: "not-listed",
            profiles: [spark],
            catalogs: ["spark": catalog(local: ["other"])],
            currentProviderID: "spark"
        )

        #expect(resolved == nil)
    }

    @Test func `missing catalog entries are skipped`() {
        let spark = profile("DGX Spark", "spark", baseURL: "http://192.168.0.87:8000/v1")
        let deepseek = profile("Spark - DeepSeek v4", "deepseek", baseURL: "http://192.168.0.87:8888/v1")
        let resolved = ModelProviderResolver.resolve(
            modelID: "deepseek-v4-flash-0731",
            profiles: [spark, deepseek],
            catalogs: ["deepseek": catalog(local: ["deepseek-v4-flash-0731"])],
            currentProviderID: "spark"
        )

        #expect(resolved == "deepseek")
    }

    @Test func `local listing beats current providers remote listing`() {
        let spark = profile("DGX Spark", "spark", baseURL: "http://192.168.0.87:8000/v1")
        let local = profile("llmserverplus", "local", baseURL: "http://127.0.0.1:5801")
        let modelID = "ornith-ai/Ornith-1.5-35B-A3B-MLX"
        let catalogs = [
            "spark": catalog(remote: [modelID]),
            "local": catalog(local: [modelID])
        ]

        let resolved = ModelProviderResolver.resolve(
            modelID: modelID,
            profiles: [spark, local],
            catalogs: catalogs,
            currentProviderID: "spark"
        )

        #expect(resolved == "local")
    }

    @Test func `owner prefers local listing over earlier remote listing`() {
        let spark = profile("DGX Spark", "spark", baseURL: "http://192.168.0.87:8000/v1")
        let local = profile("llmserverplus", "local", baseURL: "http://127.0.0.1:5801")
        let modelID = "ornith-ai/Ornith-1.5-35B-A3B-MLX"
        let catalogs = [
            "spark": catalog(remote: [modelID]),
            "local": catalog(local: [modelID])
        ]

        let owner = ModelProviderResolver.owner(
            of: modelID,
            profiles: [spark, local],
            catalogs: catalogs
        )

        #expect(owner == "local")
    }

    @Test func `preferred provider wins when it serves the model`() {
        let spark = profile("DGX Spark", "spark", baseURL: "http://192.168.0.87:8000/v1")
        let local = profile("llmserverplus", "local", baseURL: "http://127.0.0.1:5801")
        let modelID = "Openrouter/x-ai/grok-4.3"
        let catalogs = [
            "spark": catalog(remote: [modelID]),
            "local": catalog(remote: [modelID])
        ]

        let resolved = ModelProviderResolver.resolve(
            modelID: modelID,
            profiles: [spark, local],
            catalogs: catalogs,
            currentProviderID: "spark",
            preferredProviderID: "local"
        )

        #expect(resolved == "local")
    }

    @Test func `loopback local listing wins when current does not serve the model`() {
        let spark = profile("DGX Spark", "spark", baseURL: "http://192.168.0.87:8000/v1")
        let local = profile("llmserverplus", "local", baseURL: "http://127.0.0.1:5801")
        let lanPeer = profile("Studio", "studio", baseURL: "http://192.168.0.12:1234/v1")
        let modelID = "ornith-ai/Ornith-1.5-35B-A3B-MLX"
        let catalogs = [
            "spark": catalog(),
            "studio": catalog(local: [modelID]),
            "local": catalog(local: [modelID])
        ]

        let resolved = ModelProviderResolver.resolve(
            modelID: modelID,
            profiles: [spark, lanPeer, local],
            catalogs: catalogs,
            currentProviderID: "spark"
        )

        #expect(resolved == "local")
    }
}
