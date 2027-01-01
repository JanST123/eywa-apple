import Foundation
import Security

nonisolated struct StoredSession: Codable, Sendable, Equatable {
    let homeserverURL: String
    let userID: String
    let deviceID: String
    let accessToken: String
    let refreshToken: String?
    let storePassphrase: String
    let slidingSyncVersion: String?
}

nonisolated enum KeychainError: LocalizedError {
    case encodingFailed
    case decodingFailed
    case unhandledStatus(OSStatus)

    var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Sitzungsdaten konnten nicht kodiert werden."
        case .decodingFailed:
            return "Gespeicherte Sitzungsdaten konnten nicht gelesen werden."
        case .unhandledStatus(let status):
            return "Keychain-Fehler (Status \(status))."
        }
    }
}

nonisolated final class KeychainStore: Sendable {
    private let service: String
    private let account = "primary-matrix-session"

    init(service: String = SharedAppConfig.keychainService) {
        self.service = service
    }

    private func baseQuery(useDataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        #if os(macOS)
        if useDataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        #endif
        return query
    }

    func saveSession(_ session: StoredSession) throws {
        guard let data = try? JSONEncoder().encode(session) else {
            throw KeychainError.encodingFailed
        }

        let query = baseQuery(useDataProtection: true)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery.merge(attributes) { _, new in new }
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError.unhandledStatus(addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw KeychainError.unhandledStatus(updateStatus)
        }
    }

    func loadSession() throws -> StoredSession? {
        if let session = try loadFromKeychain(useDataProtection: true) {
            return session
        }

        #if os(macOS)
        // One-time migration from legacy macOS login Keychain into Data Protection Keychain
        // so the Notification Service Extension can read the shared session without UI interaction.
        if let legacySession = try? loadFromKeychain(useDataProtection: false) {
            try? saveSession(legacySession)
            return legacySession
        }
        #endif

        return nil
    }

    private func loadFromKeychain(useDataProtection: Bool) throws -> StoredSession? {
        var query = baseQuery(useDataProtection: useDataProtection)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = item as? Data else {
            throw KeychainError.unhandledStatus(status)
        }
        guard let session = try? JSONDecoder().decode(StoredSession.self, from: data) else {
            throw KeychainError.decodingFailed
        }
        return session
    }

    func clearSession() {
        SecItemDelete(baseQuery(useDataProtection: true) as CFDictionary)
        #if os(macOS)
        SecItemDelete(baseQuery(useDataProtection: false) as CFDictionary)
        #endif
    }

    static func generateStorePassphrase() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
    }
}
