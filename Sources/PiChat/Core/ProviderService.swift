import Foundation
import Observation

@MainActor
@Observable
public final class ProviderService {
    public var providerProfiles: [ProviderProfile] = []
    public var selectedProviderProfileID: String = ""
    public var lastUsedProviderProfileID: String?
    public var providerFactory: ((String, AgentSession?) -> any Provider)?

    private let credentialStore: ProviderCredentialStore
    private var cachedAuthTokens: [String: String] = [:]
    private var missingAuthTokens = Set<String>()

    public init(credentialStore: ProviderCredentialStore) {
        self.credentialStore = credentialStore
    }

    // MARK: - Auth

    public func authToken(for providerID: String) -> String? {
        if let token = cachedAuthTokens[providerID] {
            return token
        }
        if missingAuthTokens.contains(providerID) {
            return nil
        }

        guard let token = credentialStore.authToken(for: providerID), !token.isEmpty else {
            missingAuthTokens.insert(providerID)
            return nil
        }
        cachedAuthTokens[providerID] = token
        return token
    }

    public func cachedAuthToken(for providerID: String) -> String? {
        cachedAuthTokens[providerID]
    }

    public func setAuthToken(_ token: String?, for providerID: String) {
        credentialStore.setAuthToken(token, for: providerID)
        if let token, !token.isEmpty {
            cachedAuthTokens[providerID] = token
            missingAuthTokens.remove(providerID)
        } else {
            cachedAuthTokens.removeValue(forKey: providerID)
            missingAuthTokens.insert(providerID)
        }
    }

    // MARK: - Profile CRUD

    public func saveProviderProfile(_ profile: ProviderProfile, authToken: String?) {
        if let index = providerProfiles.firstIndex(where: { $0.id == profile.id }) {
            providerProfiles[index] = profile
        } else {
            providerProfiles.append(profile)
        }
        setAuthToken(authToken, for: profile.id)
        selectedProviderProfileID = profile.id
        lastUsedProviderProfileID = profile.id
    }

    public func deleteProviderProfile(_ providerID: String) {
        guard
            providerProfiles.count > 1,
            let index = providerProfiles.firstIndex(where: { $0.id == providerID }) else
        {
            return
        }
        providerProfiles.remove(at: index)
        setAuthToken(nil, for: providerID)
        if selectedProviderProfileID == providerID {
            selectedProviderProfileID = providerProfiles[0].id
        }
        if lastUsedProviderProfileID == providerID {
            lastUsedProviderProfileID = providerProfiles[0].id
        }
    }

    public func moveProviderProfile(from source: IndexSet, to destination: Int) {
        let moved = source.map { providerProfiles[$0] }
        let remaining = providerProfiles.enumerated()
            .filter { !source.contains($0.offset) }
            .map(\.element)
        let insertAt = destination - source.count(where: { $0 < destination })
        var result = remaining
        result.insert(contentsOf: moved, at: max(0, min(insertAt, result.count)))
        providerProfiles = result
    }

    // MARK: - Selection

    public func selectProviderProfile(_ providerID: String) {
        guard providerProfiles.contains(where: { $0.id == providerID }) else { return }
        selectedProviderProfileID = providerID
        lastUsedProviderProfileID = providerID
    }

    public func currentProviderProfile() -> ProviderProfile? {
        providerProfiles.first(where: { $0.id == selectedProviderProfileID }) ?? providerProfiles.first
    }

    public func resolvedProviderProfile(for session: AgentSession?) -> ProviderProfile? {
        if
            let providerID = session?.selectedProviderID, !providerID.isEmpty,
            let profile = providerProfiles.first(where: { $0.id == providerID })
        {
            return profile
        }
        return currentProviderProfile()
    }

    public func defaultProviderIDForNewSession() -> String {
        if providerProfiles.count == 1, let only = providerProfiles.first?.id {
            selectedProviderProfileID = only
            lastUsedProviderProfileID = only
            return only
        }
        if
            let lastUsedProviderProfileID,
            providerProfiles.contains(where: { $0.id == lastUsedProviderProfileID })
        {
            selectedProviderProfileID = lastUsedProviderProfileID
            return lastUsedProviderProfileID
        }
        let fallback = currentProviderProfile()?.id ?? providerProfiles.first?.id ?? ""
        selectedProviderProfileID = fallback
        lastUsedProviderProfileID = fallback
        return fallback
    }

    // MARK: - Factory

    public func makeProvider(
        for modelID: String,
        session: AgentSession?,
        providerBaseURL: String,
        requestTimeout: Double
    ) -> any Provider {
        if let factory = providerFactory {
            return factory(modelID, session)
        }
        if ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MODE"] == "1" {
            return UITestProvider(modelID: modelID)
        }
        let profile = resolvedProviderProfile(for: session) ?? ProviderProfile.defaultLocal(baseURL: providerBaseURL)
        return OpenAIProvider(
            name: profile.name,
            modelID: modelID,
            baseURL: URL(string: profile.baseURL) ?? URL(string: "http://127.0.0.1:5801")!,
            authToken: authToken(for: profile.id),
            timeoutIntervalForRequest: requestTimeout
        )
    }

    // MARK: - Normalization

    public func normalizeProviderSelection(providerBaseURL: String) {
        if providerProfiles.isEmpty {
            providerProfiles = [ProviderProfile.defaultLocal(baseURL: providerBaseURL)]
        }
        if !providerProfiles.contains(where: { $0.id == selectedProviderProfileID }) {
            selectedProviderProfileID = providerProfiles[0].id
        }
        if
            let lastUsedProviderProfileID,
            !providerProfiles.contains(where: { $0.id == lastUsedProviderProfileID })
        {
            self.lastUsedProviderProfileID = selectedProviderProfileID
        } else if lastUsedProviderProfileID == nil {
            lastUsedProviderProfileID = selectedProviderProfileID
        }
    }

    public func defaultProviderProfile(baseURL: String) -> ProviderProfile {
        ProviderProfile.defaultLocal(baseURL: baseURL)
    }
}
