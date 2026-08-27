import Foundation
@testable import PiChat
import Testing

struct ModelCatalogAggregatorTests {
    private func profile(_ name: String, _ id: String, baseURL: String) -> ProviderProfile {
        ProviderProfile(id: id, name: name, kind: .openAICompatible, baseURL: baseURL)
    }

    private func catalog(local: [String] = [], remote: [String] = []) -> ModelCatalog {
        ModelCatalog(local: local, remote: remote)
    }

    @Test func `partial cache omits local models until missing profiles load`() {
        let spark = profile("DGX Spark", "spark", baseURL: "http://192.168.0.87:8000/v1")
        let local = profile("llmserverplus", "local", baseURL: "http://127.0.0.1:5801")
        let ornith = "ornith-ai/Ornith-1.5-35B-A3B-MLX"
        let partial = [
            "spark": catalog(remote: ["Openrouter/x-ai/grok-4.3"])
        ]

        let before = ModelCatalogAggregator.aggregate(profiles: [spark, local], catalogs: partial)
        #expect(before.local.isEmpty)
        #expect(before.remoteGroups.map(\.providerID) == ["spark"])

        let full = [
            "spark": catalog(remote: ["Openrouter/x-ai/grok-4.3"]),
            "local": catalog(local: [ornith], remote: ["Openrouter/x-ai/grok-4.3"])
        ]
        let after = ModelCatalogAggregator.aggregate(profiles: [spark, local], catalogs: full)
        #expect(after.local == [ornith])
        #expect(after.remoteGroups.map(\.providerID) == ["spark", "local"])
    }

    @Test func `aggregating local models drops duplicates across profiles`() {
        let spark = profile("DGX Spark", "spark", baseURL: "http://192.168.0.87:8000/v1")
        let local = profile("llmserverplus", "local", baseURL: "http://127.0.0.1:5801")
        let ornith = "ornith-ai/Ornith-1.5-35B-A3B-MLX"
        let catalogs = [
            "spark": catalog(local: [ornith]),
            "local": catalog(local: [ornith, "AtomicChat/ornith-9b-MLX-8bit"])
        ]

        let snapshot = ModelCatalogAggregator.aggregate(profiles: [spark, local], catalogs: catalogs)
        #expect(snapshot.local == [ornith, "AtomicChat/ornith-9b-MLX-8bit"])
        #expect(snapshot.localGroups.map(\.providerID) == ["spark", "local"])
        #expect(snapshot.localGroups[0].models == [ornith])
        #expect(snapshot.localGroups[1].models == [ornith, "AtomicChat/ornith-9b-MLX-8bit"])
    }

    @Test func `remote groups keep the serving profile identity`() {
        let spark = profile("DGX Spark", "spark", baseURL: "http://192.168.0.87:8000/v1")
        let local = profile("llmserverplus", "local", baseURL: "http://127.0.0.1:5801")
        let catalogs = [
            "local": catalog(remote: ["Openrouter/minimax/minimax-m3", "Nvidia/nvidia/ai-synthetic-video-detector"])
        ]

        let snapshot = ModelCatalogAggregator.aggregate(profiles: [spark, local], catalogs: catalogs)
        #expect(snapshot.remoteGroups.count == 1)
        #expect(snapshot.remoteGroups[0].providerName == "llmserverplus")
        #expect(snapshot.remoteGroups[0].providerID == "local")
        #expect(snapshot.remoteGroups[0].models == [
            "Nvidia/nvidia/ai-synthetic-video-detector",
            "Openrouter/minimax/minimax-m3"
        ])
    }
}
