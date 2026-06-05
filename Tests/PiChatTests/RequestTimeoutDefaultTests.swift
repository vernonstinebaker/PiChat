import Foundation
@testable import PIChat
import Testing

@Suite struct RequestTimeoutDefaultTests {
    @MainActor
    @Test func localProviderBaseURLDefaultsTo600sTimeout() {
        let suiteName = "pichat-timeout-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("http://127.0.0.1:5801", forKey: "providerBaseURL")
        let state = AppState(credentialStore: InMemoryCredentialStore(), defaults: defaults)

        #expect(state.requestTimeout == 600.0)
    }

    @MainActor
    @Test func remoteProviderBaseURLDefaultsTo60sTimeout() {
        let suiteName = "pichat-timeout-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("https://api.openai.com", forKey: "providerBaseURL")
        let state = AppState(credentialStore: InMemoryCredentialStore(), defaults: defaults)

        #expect(state.requestTimeout == 60.0)
    }

    @MainActor
    @Test func explicitTimeoutOverridesLocalDefault() {
        let suiteName = "pichat-timeout-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("http://127.0.0.1:5801", forKey: "providerBaseURL")
        defaults.set(180.0, forKey: "requestTimeout")
        let state = AppState(credentialStore: InMemoryCredentialStore(), defaults: defaults)

        #expect(state.requestTimeout == 180.0)
    }
}
