import Foundation
@testable import PiChat
import Testing

struct ProviderProfileTests {
    // MARK: - Hashable

    @Test func `equal profiles have equal hash values`() {
        let profileA = ProviderProfile(
            id: "abc",
            name: "Local",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        let profileB = ProviderProfile(
            id: "abc",
            name: "Local",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        #expect(profileA == profileB)
        #expect(profileA.hashValue == profileB.hashValue)
    }

    @Test func `profiles usable as set elements`() {
        let profile = ProviderProfile(
            id: "abc",
            name: "Local",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        var set: Set<ProviderProfile> = []
        set.insert(profile)
        set.insert(profile)
        #expect(set.count == 1)
        #expect(set.contains(profile))
    }

    @Test func `profiles usable as dictionary keys`() {
        let profile = ProviderProfile(
            id: "abc",
            name: "Local",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        var dict: [ProviderProfile: String] = [:]
        dict[profile] = "value"
        #expect(dict[profile] == "value")
    }

    @Test func `different I ds are not equal`() {
        let profileA = ProviderProfile(
            id: "aaa",
            name: "Same Name",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        let profileB = ProviderProfile(
            id: "bbb",
            name: "Same Name",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        #expect(profileA != profileB)
    }

    @Test func `provider kind is hashable`() {
        let kinds: Set<ProviderKind> = [.openAICompatible, .openAICompatible]
        #expect(kinds.count == 1)
    }
}
