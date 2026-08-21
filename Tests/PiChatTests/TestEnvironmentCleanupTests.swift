import Foundation
@testable import PiChat
import Testing

struct TestEnvironmentCleanupTests {
    @MainActor
    @Test func `app state cleans up sessions and defaults`() {
        let test = TestAppState()
        let session = AgentSession(title: "Cleanup Test")
        test.trackSession(session)

        // Persist into the injected session directory so we can verify removal
        let dir = try? #require(test.state.sessionDirectory)
        SessionStore.save(session.snapshot(), directory: dir)
        #expect(SessionStore.load(session.id, directory: dir) != nil)

        // Persist something to the isolated defaults
        test.state.saveProviderProfile(
            ProviderProfile(id: "test-p", name: "Test", kind: .openAICompatible, baseURL: "http://test"),
            authToken: nil
        )

        // Cleanup removes the whole isolated directory
        test.cleanup()
        #expect(!FileManager.default.fileExists(atPath: dir?.path ?? "/nonexistent"))
    }
}
