import Foundation
@testable import PiChat
import Testing

/// Regression tests for stale provider instances after profile deletion.
/// A session whose `selectedProviderID` is empty resolves its provider from
/// the app-level selection; deleting that profile must rebuild cached
/// view models so sends no longer target the deleted provider.
@MainActor
struct ProviderProfileInvalidationTests {
    @Test func `deleting selected profile rebuilds sessions using app-level default`() async throws {
        let test = TestAppState()
        defer { test.cleanup() }

        let remote = ProviderProfile(name: "RemoteHub", kind: .openAICompatible, baseURL: "https://example.invalid/v1")
        let local = ProviderProfile(name: "Local Server", kind: .openAICompatible, baseURL: "http://127.0.0.1:5801")
        test.state.saveProviderProfile(remote, authToken: nil)
        test.state.saveProviderProfile(local, authToken: nil)
        // App-level selection points at the remote profile.
        test.state.providerService.selectProviderProfile(remote.id)

        // Session pins no provider — it inherits the app-level selection.
        let session = AgentSession(title: "Unpinned")
        session.selectedProviderID = ""
        test.state.sessionService.sessions = [session]
        test.state.sessionService.selectedSession = session
        test.trackSession(session)

        let vmBefore = test.state.agentViewModel(for: session)
        #expect(vmBefore.providerName == "RemoteHub")

        let deleted = test.state.deleteProviderProfile(remote.id)
        #expect(deleted)

        // The cached view model must be rebuilt onto a live provider.
        let vmAfter = test.state.agentViewModel(for: session)
        #expect(
            vmAfter.providerName == "Local Server",
            "Session must not keep sending to the deleted provider (was: \(vmAfter.providerName))"
        )
    }

    @Test func `deleting non-selected profile does not disturb sessions`() async throws {
        let test = TestAppState()
        defer { test.cleanup() }

        let remote = ProviderProfile(name: "RemoteHub", kind: .openAICompatible, baseURL: "https://example.invalid/v1")
        let local = ProviderProfile(name: "Local Server", kind: .openAICompatible, baseURL: "http://127.0.0.1:5801")
        test.state.saveProviderProfile(local, authToken: nil)
        test.state.saveProviderProfile(remote, authToken: nil)

        let session = AgentSession(title: "Pinned")
        session.selectedProviderID = local.id
        test.state.sessionService.sessions = [session]
        test.trackSession(session)

        _ = test.state.agentViewModel(for: session)
        #expect(test.state.deleteProviderProfile(remote.id))

        let vmAfter = test.state.agentViewModel(for: session)
        #expect(vmAfter.providerName == "Local Server")
    }
}
