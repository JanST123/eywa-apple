import Foundation
import MatrixRustSDK

nonisolated final class MatrixSessionDelegate: ClientSessionDelegate, Sendable {
    private let keychain: KeychainStore

    init(keychain: KeychainStore = KeychainStore()) {
        self.keychain = keychain
    }

    func retrieveSessionFromKeychain(userId: String) throws -> Session {
        guard let stored = try keychain.loadSession(), stored.userID == userId else {
            throw KeychainError.decodingFailed
        }
        let slidingSyncVersion: SlidingSyncVersion = {
            switch stored.slidingSyncVersion {
            case "unstable": return .unstable
            case "none": return .none
            default: return .stable
            }
        }()
        return Session(
            accessToken: stored.accessToken,
            refreshToken: stored.refreshToken,
            userId: stored.userID,
            deviceId: stored.deviceID,
            homeserverUrl: stored.homeserverURL,
            oauthData: nil,
            slidingSyncVersion: slidingSyncVersion
        )
    }

    func saveSessionInKeychain(session: Session) {
        let existingPassphrase = (try? keychain.loadSession())?.storePassphrase
            ?? KeychainStore.generateStorePassphrase()
        let versionString: String = {
            switch session.slidingSyncVersion {
            case .none: return "none"
            case .unstable: return "unstable"
            case .stable: return "stable"
            }
        }()
        let stored = StoredSession(
            homeserverURL: session.homeserverUrl,
            userID: session.userId,
            deviceID: session.deviceId,
            accessToken: session.accessToken,
            refreshToken: session.refreshToken,
            storePassphrase: existingPassphrase,
            slidingSyncVersion: versionString
        )
        try? keychain.saveSession(stored)
    }
}
