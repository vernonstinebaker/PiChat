import Foundation

public enum ProviderKind: String, Codable, Hashable, Sendable, CaseIterable {
    case openAICompatible
}

public struct ProviderProfile: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var kind: ProviderKind
    public var baseURL: String

    public init(
        id: String = UUID().uuidString,
        name: String,
        kind: ProviderKind,
        baseURL: String
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.baseURL = baseURL
    }

    public static func defaultLocal(baseURL: String = "http://127.0.0.1:5801") -> ProviderProfile {
        ProviderProfile(
            name: "Local Server",
            kind: .openAICompatible,
            baseURL: baseURL
        )
    }
}

public protocol ProviderCredentialStore: Sendable {
    func authToken(for providerID: String) -> String?
    func setAuthToken(_ token: String?, for providerID: String)
}

public final class KeychainProviderCredentialStore: ProviderCredentialStore, @unchecked Sendable {
    private let service = "plus.agility.pichat.provider-token"

    public init() {}

    public func authToken(for providerID: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: providerID,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        guard
            SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
            let data = item as? Data else
        {
            return nil
        }

        return String(data: data, encoding: .utf8)
    }

    public func setAuthToken(_ token: String?, for providerID: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: providerID
        ]

        if let token, !token.isEmpty, let data = token.data(using: .utf8) {
            let attributes = [kSecValueData as String: data]
            let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            if status == errSecItemNotFound {
                var insert = query
                insert[kSecValueData as String] = data
                SecItemAdd(insert as CFDictionary, nil)
            }
        } else {
            SecItemDelete(query as CFDictionary)
        }
    }
}

// MARK: - Validation Error

public enum ProviderValidationError: LocalizedError, Sendable {
    case invalidURL
    case badResponse(Int)
    case unreachable(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            "Invalid base URL — please check the endpoint."
        case let .badResponse(code):
            "Provider returned HTTP \(code). Check the URL and API key."
        case let .unreachable(msg):
            "Could not reach provider: \(msg)"
        }
    }
}
