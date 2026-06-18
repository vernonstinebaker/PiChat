import Foundation
@testable import PiChat
import Testing

@MainActor
struct ProviderServiceTests {
    @Test func `manages profiles independently`() {
        let store = InMemoryCredentialStore()
        let service = ProviderService(credentialStore: store)

        let profile = ProviderProfile(
            id: "p1",
            name: "Test Provider",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:5801"
        )
        service.providerProfiles = [profile]
        service.selectedProviderProfileID = "p1"

        #expect(service.selectedProviderProfileID == "p1")
        #expect(service.providerProfiles.count == 1)
    }

    @Test func `make provider returns correct provider`() {
        let store = InMemoryCredentialStore()
        let service = ProviderService(credentialStore: store)

        let profile = ProviderProfile(
            id: "remote",
            name: "Remote Provider",
            kind: .openAICompatible,
            baseURL: "https://example.com/v1"
        )
        service.providerProfiles = [profile]
        service.selectedProviderProfileID = "remote"

        let provider = service.makeProvider(
            for: "test-model",
            session: nil,
            providerBaseURL: "http://127.0.0.1:5801",
            requestTimeout: 60
        )

        #expect(provider.name == "Remote Provider")
        #expect(provider.modelID == "test-model")
    }

    @Test func `select profile updates selection`() {
        let store = InMemoryCredentialStore()
        let service = ProviderService(credentialStore: store)

        let p1 = ProviderProfile(id: "local", name: "Local", kind: .openAICompatible, baseURL: "http://127.0.0.1:5801")
        let p2 = ProviderProfile(
            id: "remote",
            name: "Remote",
            kind: .openAICompatible,
            baseURL: "https://example.com/v1"
        )
        service.providerProfiles = [p1, p2]
        service.selectedProviderProfileID = "local"
        service.lastUsedProviderProfileID = "local"

        service.selectProviderProfile("remote")

        #expect(service.selectedProviderProfileID == "remote")
        #expect(service.lastUsedProviderProfileID == "remote")
    }

    @Test func `save profile adds new profile and selects it`() {
        let store = InMemoryCredentialStore()
        let service = ProviderService(credentialStore: store)

        let profile = ProviderProfile(id: "new", name: "New", kind: .openAICompatible, baseURL: "http://127.0.0.1:5801")
        service.saveProviderProfile(profile, authToken: "secret")

        #expect(service.providerProfiles.contains(where: { $0.id == "new" }))
        #expect(service.authToken(for: "new") == "secret")
        #expect(service.selectedProviderProfileID == "new")
    }

    @Test func `auth token caches store reads`() {
        let store = CountingCredentialStore(tokens: ["remote": "secret"])
        let service = ProviderService(credentialStore: store)

        #expect(service.authToken(for: "remote") == "secret")
        #expect(service.authToken(for: "remote") == "secret")
        #expect(service.authToken(for: "remote") == "secret")
        #expect(store.readCount == 1)
    }

    @Test func `cached auth token does not read store`() {
        let store = CountingCredentialStore(tokens: ["remote": "secret"])
        let service = ProviderService(credentialStore: store)

        #expect(service.cachedAuthToken(for: "remote") == nil)
        #expect(store.readCount == 0)

        #expect(service.authToken(for: "remote") == "secret")
        #expect(service.cachedAuthToken(for: "remote") == "secret")
        #expect(store.readCount == 1)
    }

    @Test func `auth token caches missing store reads`() {
        let store = CountingCredentialStore()
        let service = ProviderService(credentialStore: store)

        #expect(service.authToken(for: "remote") == nil)
        #expect(service.authToken(for: "remote") == nil)
        #expect(store.readCount == 1)
    }

    @Test func `delete profile removes profile and clears token`() {
        let store = InMemoryCredentialStore(tokens: ["remote": "secret-token"])
        let service = ProviderService(credentialStore: store)

        let p1 = ProviderProfile(id: "local", name: "Local", kind: .openAICompatible, baseURL: "http://127.0.0.1:5801")
        let p2 = ProviderProfile(
            id: "remote",
            name: "Remote",
            kind: .openAICompatible,
            baseURL: "https://example.com/v1"
        )
        service.providerProfiles = [p1, p2]
        service.selectedProviderProfileID = "remote"
        service.lastUsedProviderProfileID = "remote"

        service.deleteProviderProfile("remote")

        #expect(service.providerProfiles.map(\.id) == ["local"])
        #expect(store.authToken(for: "remote") == nil)
        #expect(service.selectedProviderProfileID == "local")
        #expect(service.lastUsedProviderProfileID == "local")
    }

    @Test func `resolved profile falls back to selected then first`() {
        let store = InMemoryCredentialStore()
        let service = ProviderService(credentialStore: store)

        let p1 = ProviderProfile(id: "a", name: "A", kind: .openAICompatible, baseURL: "http://127.0.0.1:5801")
        let p2 = ProviderProfile(id: "b", name: "B", kind: .openAICompatible, baseURL: "http://127.0.0.1:5801")
        service.providerProfiles = [p1, p2]
        service.selectedProviderProfileID = "b"

        let resolved = service.resolvedProviderProfile(for: nil)
        #expect(resolved?.id == "b")
    }

    @Test func `resolved profile prefers session provider ID`() {
        let store = InMemoryCredentialStore()
        let service = ProviderService(credentialStore: store)

        let p1 = ProviderProfile(id: "a", name: "A", kind: .openAICompatible, baseURL: "http://127.0.0.1:5801")
        let p2 = ProviderProfile(id: "b", name: "B", kind: .openAICompatible, baseURL: "http://127.0.0.1:5801")
        service.providerProfiles = [p1, p2]
        service.selectedProviderProfileID = "a"

        let session = AgentSession(title: "Test")
        session.selectedProviderID = "b"

        let resolved = service.resolvedProviderProfile(for: session)
        #expect(resolved?.id == "b")
    }

    @Test func `default provider ID for new session returns only profile`() {
        let store = InMemoryCredentialStore()
        let service = ProviderService(credentialStore: store)
        service.providerProfiles = [
            ProviderProfile(id: "only", name: "Only", kind: .openAICompatible, baseURL: "http://127.0.0.1:5801")
        ]

        let result = service.defaultProviderIDForNewSession()
        #expect(result == "only")
        #expect(service.selectedProviderProfileID == "only")
    }

    @Test func `default provider ID for new session returns last used when available`() {
        let store = InMemoryCredentialStore()
        let service = ProviderService(credentialStore: store)
        service.providerProfiles = [
            ProviderProfile(id: "a", name: "A", kind: .openAICompatible, baseURL: "http://127.0.0.1:5801"),
            ProviderProfile(id: "b", name: "B", kind: .openAICompatible, baseURL: "http://127.0.0.1:5801")
        ]
        service.lastUsedProviderProfileID = "b"

        let result = service.defaultProviderIDForNewSession()
        #expect(result == "b")
    }
}

private final class CountingCredentialStore: ProviderCredentialStore, @unchecked Sendable {
    var readCount = 0
    private var tokens: [String: String]

    init(tokens: [String: String] = [:]) {
        self.tokens = tokens
    }

    func authToken(for providerID: String) -> String? {
        readCount += 1
        return tokens[providerID]
    }

    func setAuthToken(_ token: String?, for providerID: String) {
        if let token, !token.isEmpty {
            tokens[providerID] = token
        } else {
            tokens.removeValue(forKey: providerID)
        }
    }
}
