import Foundation
@testable import PIChat
import Testing

@MainActor
final class TestAppState {
    let state: AppState
    let defaults: UserDefaults
    private let suiteName: String
    private var trackedSessionIDs: [UUID] = []

    init(credentialStore: any ProviderCredentialStore = InMemoryCredentialStore()) {
        suiteName = "pichat-test-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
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
    }
}
