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
}
