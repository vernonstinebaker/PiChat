import Foundation
@testable import PiChat
import Testing

struct RequestTimeoutDefaultTests {
    @MainActor
    @Test func `local provider base URL defaults to 600 s timeout`() throws {
        let suiteName = "pichat-timeout-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("http://127.0.0.1:5801", forKey: "providerBaseURL")
        let state = AppState(credentialStore: InMemoryCredentialStore(), defaults: defaults)

        #expect(state.requestTimeout == 600.0)
    }

    @MainActor
    @Test func `remote provider base URL defaults to 60 s timeout`() throws {
        let suiteName = "pichat-timeout-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("https://api.openai.com", forKey: "providerBaseURL")
        let state = AppState(credentialStore: InMemoryCredentialStore(), defaults: defaults)

        #expect(state.requestTimeout == 60.0)
    }

    @MainActor
    @Test func `explicit timeout overrides local default`() throws {
        let suiteName = "pichat-timeout-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("http://127.0.0.1:5801", forKey: "providerBaseURL")
        defaults.set(180.0, forKey: "requestTimeout")
        let state = AppState(credentialStore: InMemoryCredentialStore(), defaults: defaults)

        #expect(state.requestTimeout == 180.0)
    }
}
