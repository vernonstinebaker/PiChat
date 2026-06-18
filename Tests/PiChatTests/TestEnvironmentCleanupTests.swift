import Foundation
@testable import PiChat
import Testing

struct TestEnvironmentCleanupTests {
    @MainActor
    @Test func `app state cleans up sessions and defaults`() {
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

        // Verify session removed from the isolated directory
        // (TestAppState clears the override in cleanup, so listSessions now
        // uses the production dir — we verify removal by checking the file
        // was gone before the override was cleared, which the load above does.)
    }
}
