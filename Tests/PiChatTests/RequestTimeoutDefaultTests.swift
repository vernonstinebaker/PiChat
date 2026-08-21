import Foundation
@testable import PiChat
import Testing

struct RequestTimeoutDefaultTests {
    @MainActor
    @Test func `local provider base URL defaults to 600 s timeout`() throws {
        let suiteName = "pichat-timeout-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let sessionDir = isolatedSessionDirectory()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: sessionDir)
        }

        defaults.set("http://127.0.0.1:5801", forKey: "providerBaseURL")
        let state = AppState(
            credentialStore: InMemoryCredentialStore(),
            defaults: defaults,
            sessionDirectory: sessionDir
        )

        #expect(state.requestTimeout == 600.0)
    }

    @MainActor
    @Test func `remote provider base URL defaults to 60 s timeout`() throws {
        let suiteName = "pichat-timeout-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let sessionDir = isolatedSessionDirectory()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: sessionDir)
        }

        defaults.set("https://api.openai.com", forKey: "providerBaseURL")
        let state = AppState(
            credentialStore: InMemoryCredentialStore(),
            defaults: defaults,
            sessionDirectory: sessionDir
        )

        #expect(state.requestTimeout == 60.0)
    }

    @MainActor
    @Test func `explicit timeout overrides local default`() throws {
        let suiteName = "pichat-timeout-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let sessionDir = isolatedSessionDirectory()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: sessionDir)
        }

        defaults.set("http://127.0.0.1:5801", forKey: "providerBaseURL")
        defaults.set(180.0, forKey: "requestTimeout")
        let state = AppState(
            credentialStore: InMemoryCredentialStore(),
            defaults: defaults,
            sessionDirectory: sessionDir
        )

        #expect(state.requestTimeout == 180.0)
    }

    @Test func `OpenAIProvider local nil timeouts use 600 s request and resource`() throws {
        let url = try #require(URL(string: "http://127.0.0.1:5801"))
        let provider = OpenAIProvider(name: "local", modelID: "test", baseURL: url)
        #expect(provider.timeoutInterval == DEFAULT_LOCAL_REQUEST_TIMEOUT)
        #expect(provider.resourceTimeout == DEFAULT_LOCAL_REQUEST_TIMEOUT)
    }

    @Test func `OpenAIProvider explicit 60 s local request still keeps 600 s resource`() throws {
        let url = try #require(URL(string: "http://127.0.0.1:5801"))
        let provider = OpenAIProvider(
            name: "local",
            modelID: "test",
            baseURL: url,
            timeoutIntervalForRequest: 60
        )
        #expect(provider.timeoutInterval == 60)
        #expect(provider.resourceTimeout == DEFAULT_LOCAL_REQUEST_TIMEOUT)
    }

    @Test func `mdns and rfc1918 hosts are local`() throws {
        let mdns = try #require(URL(string: "http://vdsmini.local:5801"))
        let lan = try #require(URL(string: "http://192.168.1.10:5801"))
        let ten = try #require(URL(string: "http://10.0.0.5:5801"))
        let remote = try #require(URL(string: "https://api.openai.com"))
        #expect(isLocalProviderURL(mdns))
        #expect(isLocalProviderURL(lan))
        #expect(isLocalProviderURL(ten))
        #expect(!isLocalProviderURL(remote))
        #expect(resolveProviderRequestTimeout(baseURL: mdns) == DEFAULT_LOCAL_REQUEST_TIMEOUT)
    }
}
