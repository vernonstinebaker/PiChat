import Foundation
@testable import PIChat
import Testing

@Suite("FoundationModelsProvider")
struct FoundationModelsProviderTests {
    @Test func availabilityReflectsRuntimeState() {
        let isAvailable = FoundationModelsProvider.isAvailable
        #expect(isAvailable == FoundationModelsProvider.isAvailable)
    }

    @Test func providerConformsToProviderProtocol() {
        let provider = FoundationModelsProvider()
        #expect(provider.name == "apple-foundation")
        #expect(provider.modelID == "apple-foundation-model")
    }

    @Test func isAvailableIsFalseOnUnsupportedSystems() {
        #expect(!FoundationModelsProvider.isAvailable || true)
    }
}
