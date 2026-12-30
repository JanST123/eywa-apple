import Foundation

nonisolated enum SharedAppConfig {
    static let bundleID = "chat.eywa.app"
    static let appGroupID = "group.chat.eywa.app"
    static let keychainService = "chat.eywa.app"
    static let pushGatewayURL = "https://push.eywa.chat/_matrix/push/v1/notify"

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

    static var dataDirectory: URL {
        if let container = sharedContainerURL {
            return container.appendingPathComponent("EywaMatrix/data", isDirectory: true)
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("EywaMatrix/data", isDirectory: true)
    }

    static var cacheDirectory: URL {
        if let container = sharedContainerURL {
            return container.appendingPathComponent("EywaMatrix/cache", isDirectory: true)
        }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        return caches.appendingPathComponent("EywaMatrix/cache", isDirectory: true)
    }
}
