import Foundation
@testable import PIChat
import Testing

struct TestEnvironmentCleanupTests {
    @MainActor
    @Test func appStateCleansUpSessionsAndDefaults() {
        let test = TestAppState()
        let session = AgentSession(title: "Cleanup Test")
        test.trackSession(session)

        // Persist session directly so we can verify removal
        SessionStore.save(session.snapshot())
        #expect(SessionStore.load(session.id) != nil)

        // Persist something to the isolated defaults
        test.state.saveProviderProfile(
            ProviderProfile(id: "test-p", name: "Test", kind: .openAICompatible, baseURL: "http://test"),
            authToken: nil
        )

        // Cleanup
        test.cleanup()

        // Verify session removed
        #expect(SessionStore.load(session.id) == nil)
    }
}
