import Foundation
import MatrixRustSDK
import UserNotifications

@objc(NotificationService)
nonisolated final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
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
        guard let roomID = userInfo["room_id"] as? String,
              let eventID = userInfo["event_id"] as? String
        else {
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
                .serverNameOrHomeserverUrl(serverNameOrUrl: stored.homeserverURL)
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

            switch status {
            case .event(let item):
                let senderName = item.senderInfo.displayName ?? "Jemand"
                let roomName = item.roomInfo.displayName
                content.threadIdentifier = roomID
                content.sound = .default

                switch item.event {
                case .invite:
                    content.title = roomName
                    content.body = "\(senderName) hat dich eingeladen"
                case .timeline(let timelineEvent):
                    if item.roomInfo.isDirect || item.roomInfo.isDm {
                        content.title = senderName
                    } else {
                        content.title = roomName
                        content.subtitle = senderName
                    }
                    content.body = Self.previewBody(for: timelineEvent)
                }

            case .eventRedacted:
                content.title = "Eywa!"
                content.body = "Eine Nachricht wurde gelöscht"

            case .eventNotFound, .eventFilteredOut:
                content.title = "Eywa!"
                content.body = "Neue Nachricht"
            }
        } catch {
            content.title = "Eywa!"
            content.body = "Neue Nachricht"
        }
    }

    private static func previewBody(for event: TimelineEvent) -> String {
        guard let eventContent = try? event.content() else {
            return "Neue Nachricht"
        }
        switch eventContent {
        case .messageLike(let msgLike):
            switch msgLike {
            case .roomMessage(let msgType, _):
                switch msgType {
                case .text(let t): return t.body
                case .emote(let e): return "* \(e.body)"
                case .notice(let n): return n.body
                case .image: return "📷 Bild"
                case .video: return "🎬 Video"
                case .audio(let a): return a.voice != nil ? "🎤 Sprachnachricht" : "🎵 Audio"
                case .file(let f): return "📎 \(f.filename)"
                case .location: return "📍 Standort"
                case .gallery: return "🖼️ Galerie"
                case .other(_, let body): return body.isEmpty ? "Neue Nachricht" : body
                }
            case .sticker:
                return "✨ Sticker"
            case .poll(let question):
                return "📊 Umfrage: \(question)"
            case .roomEncrypted:
                return "Verschlüsselte Nachricht"
            default:
                return "Neue Nachricht"
            }
        case .state:
            return "Chat aktualisiert"
        }
    }
}
