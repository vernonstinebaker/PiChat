@testable import PIChat

final class InMemoryCredentialStore: ProviderCredentialStore, @unchecked Sendable {
    private var tokens: [String: String]

    init(tokens: [String: String] = [:]) {
        self.tokens = tokens
    }

    func authToken(for providerID: String) -> String? {
        tokens[providerID]
    }

    func setAuthToken(_ token: String?, for providerID: String) {
        if let token, !token.isEmpty {
            tokens[providerID] = token
        } else {
            tokens.removeValue(forKey: providerID)
        }
    }
}
