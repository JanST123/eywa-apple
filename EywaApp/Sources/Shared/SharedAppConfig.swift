import Foundation

nonisolated enum SharedAppConfig {
    static let bundleID = "chat.eywa.app"
    static let keychainService = "chat.eywa.app"
    static let pushGatewayURL = "https://push.eywa.chat/_matrix/push/v1/notify"

    static var appGroupID: String {
        if let configured = Bundle.main.object(forInfoDictionaryKey: "EywaAppGroupID") as? String,
           !configured.isEmpty,
           !configured.contains("$(")
        {
            return configured
        }
        return "group.chat.eywa.app"
    }

    /// Uses `chat.eywa.app.dev` (APNs Sandbox) in Debug builds and `chat.eywa.app` (APNs Production) in Release builds.
    static var pushAppID: String {
        #if DEBUG
        return "\(bundleID).dev"
        #else
        return bundleID
        #endif
    }

    static var sharedContainerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    static var legacyDataDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("EywaMatrix/data", isDirectory: true)
    }

    static var dataDirectory: URL {
        if let container = sharedContainerURL {
            return container.appendingPathComponent("EywaMatrix/data", isDirectory: true)
        }
        return legacyDataDirectory
    }

    static var cacheDirectory: URL {
        if let container = sharedContainerURL {
            return container.appendingPathComponent("EywaMatrix/cache", isDirectory: true)
        }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        return caches.appendingPathComponent("EywaMatrix/cache", isDirectory: true)
    }

    /// Migrates an existing SQLite crypto/state store from the legacy sandbox `Application Support`
    /// folder into the shared App Group container once, so existing Megolm keys are not lost
    /// when App Groups become active.
    static func migrateLegacyStoreIfNeeded() {
        guard let container = sharedContainerURL else { return }
        let fm = FileManager.default
        let targetDir = container.appendingPathComponent("EywaMatrix/data", isDirectory: true)
        let marker = targetDir.appendingPathComponent(".migrated-from-legacy")
        guard !fm.fileExists(atPath: marker.path) else { return }

        let legacyDir = legacyDataDirectory
        let legacyCrypto = legacyDir.appendingPathComponent("matrix-sdk-crypto.sqlite3")
        guard fm.fileExists(atPath: legacyCrypto.path) else { return }

        let targetCrypto = targetDir.appendingPathComponent("matrix-sdk-crypto.sqlite3")
        let legacySize = (try? fm.attributesOfItem(atPath: legacyCrypto.path)[.size] as? NSNumber)?.int64Value ?? 0
        let targetSize = (try? fm.attributesOfItem(atPath: targetCrypto.path)[.size] as? NSNumber)?.int64Value ?? 0

        if !fm.fileExists(atPath: targetCrypto.path) || legacySize > targetSize {
            try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            if let entries = try? fm.contentsOfDirectory(at: legacyDir, includingPropertiesForKeys: nil) {
                for src in entries {
                    let dst = targetDir.appendingPathComponent(src.lastPathComponent)
                    try? fm.removeItem(at: dst)
                    try? fm.copyItem(at: src, to: dst)
                }
            }
        }

        try? Data("migrated".utf8).write(to: marker)
    }
}
