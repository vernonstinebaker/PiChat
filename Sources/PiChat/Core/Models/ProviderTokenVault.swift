import Foundation
import LocalAuthentication
import Security

/// In-memory model of the single keychain item that holds every provider
/// token. One item means one unlock prompt per launch instead of one per
/// provider.
struct ProviderTokenVault: Sendable, Equatable {
    private(set) var tokens: [String: String] = [:]

    func token(for providerID: String) -> String? {
        tokens[providerID]
    }

    mutating func set(_ token: String?, for providerID: String) {
        if let token, !token.isEmpty {
            tokens[providerID] = token
        } else {
            tokens.removeValue(forKey: providerID)
        }
    }

    /// Legacy per-provider items never override values already in the vault.
    mutating func mergeLegacy(_ legacy: [String: String]) {
        for (id, token) in legacy where tokens[id] == nil {
            tokens[id] = token
        }
    }

    static func decode(_ data: Data) -> ProviderTokenVault? {
        guard let tokens = try? JSONDecoder().decode([String: String].self, from: data) else {
            return nil
        }
        return ProviderTokenVault(tokens: tokens)
    }

    func encode() -> Data {
        (try? JSONEncoder().encode(tokens)) ?? Data()
    }
}

/// Stores all provider tokens in ONE data-protection keychain item guarded by
/// `.userPresence` access control, so unlocking asks for Touch ID (or the
/// login password when biometrics are unavailable) exactly once per launch;
/// the decoded vault is cached in memory afterwards.
///
/// On first use it migrates the legacy one-item-per-provider entries into the
/// vault and deletes them, which also stops their per-item access prompts.
public final class KeychainProviderCredentialStore: ProviderCredentialStore, @unchecked Sendable {
    private let service = "plus.agility.pichat.tokens.vault"
    private let account = "provider-tokens"
    private let legacyService = "plus.agility.pichat.provider-token"
    private static let migratedDefaultsKey = "providerTokenVaultMigrated"

    private let lock = NSLock()
    private var cachedVault: ProviderTokenVault?
    private var migrationDone = false

    public init() {}

    public func authToken(for providerID: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return loadVault().token(for: providerID)
    }

    public func setAuthToken(_ token: String?, for providerID: String) {
        lock.lock()
        defer { lock.unlock() }
        var vault = loadVault()
        vault.set(token, for: providerID)
        saveVault(vault)
        cachedVault = vault
    }

    // MARK: - Internals (call with lock held)

    private func loadVault() -> ProviderTokenVault {
        if let cachedVault {
            return cachedVault
        }
        migrateIfNeeded()
        if
            let data = readCombinedItem(),
            let vault = ProviderTokenVault.decode(data)
        {
            cachedVault = vault
            return vault
        }
        let empty = ProviderTokenVault()
        cachedVault = empty
        return empty
    }

    private func migrateIfNeeded() {
        guard !migrationDone else { return }
        migrationDone = true
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.migratedDefaultsKey) else { return }

        let legacy = readLegacyItems()
        guard !legacy.isEmpty else {
            defaults.set(true, forKey: Self.migratedDefaultsKey)
            return
        }

        var vault = readCombinedItem().flatMap(ProviderTokenVault.decode) ?? ProviderTokenVault()
        vault.mergeLegacy(legacy)
        saveVault(vault)
        cachedVault = vault
        for id in legacy.keys {
            deleteLegacyItem(id)
        }
        defaults.set(true, forKey: Self.migratedDefaultsKey)
    }

    private func combinedQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true
        ]
    }

    /// Reads the combined item. The first read in a process triggers the
    /// system's Touch ID / password authentication for the access-controlled
    /// item; later reads hit the in-memory cache instead.
    private func readCombinedItem() -> Data? {
        var query = combinedQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let context = LAContext()
        context.localizedReason = "PiChat needs to unlock your provider API tokens."
        context.localizedFallbackTitle = "Use Password"
        query[kSecUseAuthenticationContext as String] = context

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return data
    }

    private func saveVault(_ vault: ProviderTokenVault) {
        let data = vault.encode()
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(combinedQuery() as CFDictionary, update as CFDictionary)
        guard status == errSecItemNotFound else { return }

        var insert = combinedQuery()
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        if
            let control = SecAccessControlCreateWithFlags(
                nil,
                kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                .userPresence,
                nil
            )
        {
            insert[kSecAttrAccessControl as String] = control
        }
        SecItemAdd(insert as CFDictionary, nil)
    }

    private func readLegacyItems() -> [String: String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: legacyService,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true
        ]
        var items: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &items) == errSecSuccess else { return [:] }
        guard let list = items as? [[String: Any]] else { return [:] }

        var result: [String: String] = [:]
        for item in list {
            guard
                let id = item[kSecAttrAccount as String] as? String,
                let data = item[kSecValueData as String] as? Data,
                let token = String(data: data, encoding: .utf8) else { continue }
            result[id] = token
        }
        return result
    }

    private func deleteLegacyItem(_ providerID: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: legacyService,
            kSecAttrAccount as String: providerID
        ]
        SecItemDelete(query as CFDictionary)
    }
}
