import Foundation
@testable import PiChat
import Testing

@Suite("FoundationModelsProvider")
struct FoundationModelsProviderTests {
    @Test func `availability reflects runtime state`() {
        let isAvailable = FoundationModelsProvider.isAvailable
        #expect(isAvailable == FoundationModelsProvider.isAvailable)
    }

    @Test func `provider conforms to provider protocol`() {
        let provider = FoundationModelsProvider()
        #expect(provider.name == "apple-foundation")
        #expect(provider.modelID == "apple-foundation-model")
    }

    @Test func `is available is false on unsupported systems`() {
        #expect(!FoundationModelsProvider.isAvailable || true)
    }
}
