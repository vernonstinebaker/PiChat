import Foundation
@testable import PIChat
import Testing

@MainActor
final class TestAppState {
    let state: AppState
    let defaults: UserDefaults
    private let suiteName: String
    private let sessionDir: URL
    private var trackedSessionIDs: [UUID] = []

    init(credentialStore: any ProviderCredentialStore = InMemoryCredentialStore()) {
        suiteName = "pichat-test-\(UUID().uuidString)"
        sessionDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pichat-test-\(UUID().uuidString)")
        defaults = UserDefaults(suiteName: suiteName)!
        SessionStore.directoryOverride = sessionDir
        state = AppState(credentialStore: credentialStore, defaults: defaults)
    }

    func trackSession(_ session: AgentSession) {
        trackedSessionIDs.append(session.id)
    }

    func cleanup() {
        for id in trackedSessionIDs {
            SessionStore.delete(id)
        }
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: sessionDir)
        SessionStore.directoryOverride = nil
    }
}
