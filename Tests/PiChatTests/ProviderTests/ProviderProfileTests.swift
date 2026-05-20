import Foundation
@testable import PIChat
import Testing

struct ProviderProfileTests {
    // MARK: - Hashable

    @Test func equalProfilesHaveEqualHashValues() {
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

    @Test func profilesUsableAsSetElements() {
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

    @Test func profilesUsableAsDictionaryKeys() {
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

    @Test func differentIDsAreNotEqual() {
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

    @Test func providerKindIsHashable() {
        let kinds: Set<ProviderKind> = [.openAICompatible, .openAICompatible]
        #expect(kinds.count == 1)
    }
}
