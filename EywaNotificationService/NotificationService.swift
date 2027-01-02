import Foundation
import MatrixRustSDK
import OSLog
import UserNotifications

@objc(NotificationService)
nonisolated final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
    private static let logger = Logger(subsystem: "chat.eywa.app.NotificationService", category: "NSE")
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var bestAttemptContent: UNMutableNotificationContent?
    private var processingTask: Task<Void, Never>?

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        self.contentHandler = contentHandler
        let mutableContent = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        self.bestAttemptContent = mutableContent

        let userInfo = request.content.userInfo
        Self.logger.notice("didReceive keys=\(Array(userInfo.keys.map { String(describing: $0) }), privacy: .public)")
        guard let roomID = userInfo["room_id"] as? String,
              let eventID = userInfo["event_id"] as? String
        else {
            Self.logger.error("Missing room_id or event_id in userInfo")
            contentHandler(mutableContent)
            return
        }

        processingTask = Task { [self] in
            if let attempt = self.bestAttemptContent {
                await self.enrichNotification(attempt, roomID: roomID, eventID: eventID)
                self.contentHandler?(attempt)
            }
        }
    }

    override func serviceExtensionTimeWillExpire() {
        processingTask?.cancel()
        if let contentHandler, let bestAttemptContent {
            contentHandler(bestAttemptContent)
        }
    }

    private func enrichNotification(
        _ content: UNMutableNotificationContent,
        roomID: String,
        eventID: String
    ) async {
        do {
            let keychain = KeychainStore()
            guard let stored = try keychain.loadSession() else {
                content.title = "Eywa!"
                content.body = "Neue Nachricht"
                return
            }

            let dataDir = SharedAppConfig.dataDirectory
            let cacheDir = SharedAppConfig.cacheDirectory
            try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

            let client = try await ClientBuilder()
                .homeserverUrl(url: stored.homeserverURL)
                .sessionPaths(dataPath: dataDir.path, cachePath: cacheDir.path)
                .crossProcessLockConfig(crossProcessLockConfig: .multiProcess(holderName: "eywa-nse"))
                .setSessionDelegate(sessionDelegate: MatrixSessionDelegate(keychain: keychain))
                .slidingSyncVersionBuilder(versionBuilder: .discover)
                .decryptionSettings(
                    decryptionSettings: DecryptionSettings(senderDeviceTrustRequirement: .untrusted)
                )
                .systemIsMemoryConstrained()
                .build()

            let slidingSyncVersion: SlidingSyncVersion = {
                switch stored.slidingSyncVersion {
                case "unstable": return .unstable
                case "none": return .none
                default: return .stable
                }
            }()

            let session = Session(
                accessToken: stored.accessToken,
                refreshToken: stored.refreshToken,
                userId: stored.userID,
                deviceId: stored.deviceID,
                homeserverUrl: stored.homeserverURL,
                oauthData: nil,
                slidingSyncVersion: slidingSyncVersion
            )
            try await client.restoreSession(session: session)

            let notificationClient = try await client.notificationClient(processSetup: .multipleProcesses)
            let status = try await notificationClient.getNotification(roomId: roomID, eventId: eventID)

            let apsBadge = (content.userInfo["unread_count"] as? NSNumber)
                ?? (content.userInfo["aps"] as? [String: Any])?["badge"] as? NSNumber

            switch status {
            case .event(let item):
                let senderName = item.senderInfo.displayName ?? "Jemand"
                let roomName = item.roomInfo.displayName
                let isBridgeRoom = roomName.localizedCaseInsensitiveContains("whatsapp bridge")
                    || senderName.localizedCaseInsensitiveContains("whatsapp bridge")
                    || senderName.caseInsensitiveCompare("whatsappbot") == .orderedSame

                content.threadIdentifier = roomID
                if isBridgeRoom {
                    content.sound = nil
                    content.interruptionLevel = .passive
                } else {
                    content.sound = .default
                    content.badge = apsBadge ?? 1
                }

                switch item.event {
                case .invite:
                    content.title = roomName
                    content.subtitle = ""
                    content.body = "Neue Einladung von \(senderName)"
                case .timeline:
                    if item.roomInfo.isDirect || item.roomInfo.isDm {
                        content.title = "Eywa!"
                        content.subtitle = ""
                        content.body = "Neue Nachricht von \(senderName)"
                    } else {
                        content.title = roomName
                        content.subtitle = ""
                        content.body = "Neue Nachricht von \(senderName)"
                    }
                }

            case .eventRedacted:
                content.title = "Eywa!"
                content.body = "Eine Nachricht wurde gelöscht"

            case .eventNotFound, .eventFilteredOut:
                Self.logger.notice("Notification status: notFound or filteredOut")
                content.title = "Eywa!"
                content.body = "Neue Nachricht"
                content.badge = apsBadge ?? 1
            }
        } catch {
            Self.logger.error("enrichNotification failed: \(String(describing: error), privacy: .public)")
            content.title = "Eywa!"
            content.body = "Neue Nachricht"
        }
    }
}
