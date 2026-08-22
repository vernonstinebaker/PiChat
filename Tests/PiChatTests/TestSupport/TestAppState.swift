import Foundation
@testable import PiChat
import Testing

/// Creates an isolated session directory for tests that construct AppState
/// directly, so persistence never touches the real Application Support store.
func isolatedSessionDirectory() -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("pichat-test-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@MainActor
final class TestAppState {
    let state: AppState
    let defaults: UserDefaults
    let sessionDir: URL
    private let suiteName: String
    private var trackedSessionIDs: [UUID] = []

    init(credentialStore: any ProviderCredentialStore = InMemoryCredentialStore()) {
        suiteName = "pichat-test-\(UUID().uuidString)"
        sessionDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pichat-test-\(UUID().uuidString)")
        defaults = UserDefaults(suiteName: suiteName)!
        state = AppState(
            credentialStore: credentialStore,
            defaults: defaults,
            sessionDirectory: sessionDir,
            autoRefreshMCP: false
        )
    }

    func trackSession(_ session: AgentSession) {
        trackedSessionIDs.append(session.id)
    }

    func cleanup() {
        for id in trackedSessionIDs {
            SessionStore.delete(id, directory: sessionDir)
        }
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: sessionDir)
    }
}
