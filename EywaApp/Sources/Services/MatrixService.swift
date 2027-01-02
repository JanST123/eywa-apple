import Foundation
import MatrixRustSDK
import UniformTypeIdentifiers

// MARK: - Listener Bridges

private final class SyncStateBridge: SyncServiceStateObserver, @unchecked Sendable {
    private let handler: @Sendable (SyncServiceState) -> Void

    init(handler: @escaping @Sendable (SyncServiceState) -> Void) {
        self.handler = handler
    }

    func onUpdate(state: SyncServiceState) {
        handler(state)
    }
}

private final class RoomListEntriesBridge: RoomListEntriesListener, @unchecked Sendable {
    private let handler: @Sendable ([RoomListEntriesUpdate]) -> Void

    init(handler: @escaping @Sendable ([RoomListEntriesUpdate]) -> Void) {
        self.handler = handler
    }

    func onUpdate(roomEntriesUpdate: [RoomListEntriesUpdate]) {
        handler(roomEntriesUpdate)
    }
}

private final class TimelineListenerBridge: TimelineListener, @unchecked Sendable {
    private let handler: @Sendable ([TimelineDiff]) -> Void

    init(handler: @escaping @Sendable ([TimelineDiff]) -> Void) {
        self.handler = handler
    }

    func onUpdate(diff: [TimelineDiff]) {
        handler(diff)
    }
}

private final class TypingListenerBridge: TypingNotificationsListener, @unchecked Sendable {
    private let handler: @Sendable ([String]) -> Void

    init(handler: @escaping @Sendable ([String]) -> Void) {
        self.handler = handler
    }

    func call(typingUserIds: [String]) {
        handler(typingUserIds)
    }
}

// MARK: - MatrixService

enum MatrixServiceError: LocalizedError {
    case notSignedIn
    case roomNotFound
    case timelineNotReady
    case invalidMediaURL
    case bridgeResolutionFailed(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Nicht angemeldet."
        case .roomNotFound: return "Der ausgewählte Chat wurde nicht gefunden."
        case .timelineNotReady: return "Der Chatverlauf wird noch geladen."
        case .invalidMediaURL: return "Ungültige Medien-URL."
        case .bridgeResolutionFailed(let message): return message
        }
    }
}

/// Owns the `MatrixRustSDK` `Client`, `SyncService`, `RoomList`, and active room `Timeline`.
final class MatrixService {
    private let keychain = KeychainStore()
    private var client: Client?
    private var syncService: SyncService?
    private var syncStateHandle: TaskHandle?
    private var roomListService: RoomListService?
    private var roomList: RoomList?
    private var roomListEntriesHandle: TaskHandle?
    private var roomListController: RoomListDynamicEntriesController?
    private var loadedRoomPages: Int = 1
    private static let roomListPageSize: UInt32 = 500

    private var rawRooms: [Room] = []
    private var roomMap: [String: Room] = [:]

    // Active room timeline state
    private var activeRoomID: String?
    private var activeRoom: Room?
    private var activeTimeline: Timeline?
    private var activeTimelineHandle: TaskHandle?
    private var activeTypingHandle: TaskHandle?
    private var rawTimelineItems: [TimelineItem] = []

    // Active thread timeline state
    private var activeThreadRootID: String?
    private var activeThreadTimeline: Timeline?
    private var activeThreadHandle: TaskHandle?
    private var rawThreadItems: [TimelineItem] = []

    // Media source lookup & local file handles (kept alive while cached)
    private var mediaSources: [String: MediaSource] = [:]
    private var mediaFileHandles: [String: MediaFileHandle] = [:]

    var strictSecurityMode: Bool = false

    var onSyncStateChanged: ((SyncServiceState) -> Void)?
    var onRoomsUpdated: ((_ joined: [RoomSummaryItem], _ invites: [RoomSummaryItem]) -> Void)?
    var onTimelineUpdated: ((_ roomID: String, _ entries: [TimelineEntry]) -> Void)?
    var onThreadTimelineUpdated: ((_ rootEventID: String, _ entries: [TimelineEntry]) -> Void)?
    var onTypingUsersUpdated: ((_ roomID: String, _ userNames: [String]) -> Void)?

    private(set) var currentUserID: String = ""
    private(set) var currentDeviceID: String = ""
    private(set) var currentHomeserverURL: String = EywaGuardPolicy.defaultHomeserverURL

    // MARK: - Storage Paths

    private var baseDataDirectory: URL {
        SharedAppConfig.dataDirectory
    }

    private var baseCacheDirectory: URL {
        SharedAppConfig.cacheDirectory
    }

    private var mediaTempDirectory: URL {
        let dir = baseCacheDirectory.appendingPathComponent("media-files", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var searchIndexDirectory: URL {
        let dir = baseDataDirectory.appendingPathComponent("search-index", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func ensureStoreDirectories() throws {
        SharedAppConfig.migrateLegacyStoreIfNeeded()
        try FileManager.default.createDirectory(at: baseDataDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: baseCacheDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Client Builder

    private func buildClient(homeserverInput: String) async throws -> Client {
        try ensureStoreDirectories()
        let normalized = EywaGuardPolicy.normalizeHomeserverInput(homeserverInput)
        return try await ClientBuilder()
            .serverNameOrHomeserverUrl(serverNameOrUrl: normalized)
            .sessionPaths(dataPath: baseDataDirectory.path, cachePath: baseCacheDirectory.path)
            .crossProcessLockConfig(crossProcessLockConfig: .multiProcess(holderName: "eywa-app"))
            .setSessionDelegate(sessionDelegate: MatrixSessionDelegate(keychain: keychain))
            .slidingSyncVersionBuilder(versionBuilder: .discover)
            .roomKeyRecipientStrategy(strategy: .allDevices)
            .decryptionSettings(
                decryptionSettings: DecryptionSettings(senderDeviceTrustRequirement: .untrusted)
            )
            .backupDownloadStrategy(backupDownloadStrategy: .afterDecryptionFailure)
            .autoEnableCrossSigning(autoEnableCrossSigning: true)
            .autoEnableBackups(autoEnableBackups: true)
            .threadsEnabled(enabled: true, threadSubscriptions: true)
            .withSearchIndexStore(path: searchIndexDirectory.path, key: nil)
            .build()
    }

    // MARK: - Auth & Session Lifecycle

    func restoreSavedSessionIfAvailable() async throws -> Bool {
        guard let stored = try keychain.loadSession() else {
            return false
        }

        let builtClient = try await buildClient(homeserverInput: stored.homeserverURL)
        let slidingSyncVersion: SlidingSyncVersion = {
            switch stored.slidingSyncVersion {
            case "stable": return .stable
            case "unstable": return .unstable
            default: return .nativeOrDefault()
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
        try await builtClient.restoreSession(session: session)

        self.client = builtClient
        self.currentUserID = stored.userID
        self.currentDeviceID = stored.deviceID
        self.currentHomeserverURL = stored.homeserverURL

        try await startSyncAndRoomList()
        return true
    }

    func signIn(homeserver: String, username: String, password: String) async throws {
        // Start clean when signing into a new session
        await stopEverything()
        clearLocalStores()

        let builtClient = try await buildClient(homeserverInput: homeserver)
        let cleanUser = EywaGuardPolicy.normalizeUsername(username)
        let deviceName = Self.defaultDeviceDisplayName()

        try await builtClient.login(
            username: cleanUser,
            password: password,
            initialDeviceName: deviceName,
            deviceId: nil
        )

        let session = try builtClient.session()
        let stored = StoredSession(
            homeserverURL: session.homeserverUrl,
            userID: session.userId,
            deviceID: session.deviceId,
            accessToken: session.accessToken,
            refreshToken: session.refreshToken,
            storePassphrase: KeychainStore.generateStorePassphrase(),
            slidingSyncVersion: Self.encodeSlidingSyncVersion(session.slidingSyncVersion)
        )
        try keychain.saveSession(stored)

        self.client = builtClient
        self.currentUserID = session.userId
        self.currentDeviceID = session.deviceId
        self.currentHomeserverURL = session.homeserverUrl

        try await startSyncAndRoomList()
    }

    func signOut() async {
        let currentClient = self.client
        if let pushkey = PushNotificationManager.shared.pushTokenBase64, let currentClient {
            try? await currentClient.deletePusher(
                identifiers: PusherIdentifiers(pushkey: pushkey, appId: SharedAppConfig.pushAppID)
            )
        }
        await stopEverything()
        if let currentClient {
            try? await currentClient.logout()
        }
        keychain.clearSession()
        clearLocalStores()
        self.client = nil
        self.currentUserID = ""
        self.currentDeviceID = ""
    }

    // MARK: - Push Notifications (Sygnal / APNs)

    func registerPushToken(_ pushkeyBase64: String) async throws {
        guard let client else { throw MatrixServiceError.notSignedIn }
        let identifiers = PusherIdentifiers(
            pushkey: pushkeyBase64,
            appId: SharedAppConfig.pushAppID
        )
        let defaultPayload = #"{"aps":{"mutable-content":1,"sound":"default","alert":{"title":"Eywa!","body":"Neue Nachricht"}}}"#
        let kind = PusherKind.http(
            data: HttpPusherData(
                url: SharedAppConfig.pushGatewayURL,
                format: .eventIdOnly,
                defaultPayload: defaultPayload
            )
        )
        try await client.setPusher(
            identifiers: identifiers,
            kind: kind,
            appDisplayName: "Eywa!",
            deviceDisplayName: Self.defaultDeviceDisplayName(),
            profileTag: nil,
            lang: "de",
            append: false
        )
    }

    private func stopEverything() async {
        detachActiveTimeline()
        roomListEntriesHandle?.cancel()
        roomListEntriesHandle = nil
        roomListController = nil
        loadedRoomPages = 1
        roomList = nil
        roomListService = nil

        syncStateHandle?.cancel()
        syncStateHandle = nil
        if let syncService {
            await syncService.stop()
        }
        syncService = nil
        rawRooms = []
        roomMap = [:]
        mediaSources = [:]
        mediaFileHandles = [:]
    }

    private func clearLocalStores() {
        try? FileManager.default.removeItem(at: baseDataDirectory)
        try? FileManager.default.removeItem(at: baseCacheDirectory)
    }

    // MARK: - SyncService & RoomList

    private func startSyncAndRoomList() async throws {
        guard let client else { throw MatrixServiceError.notSignedIn }

        let service = try await client.syncService()
            .withRoomListTimelineLimit(limit: 20)
            .finish()
        self.syncService = service

        self.syncStateHandle = service.state(listener: SyncStateBridge { [weak self] state in
            Task { @MainActor [weak self] in
                self?.onSyncStateChanged?(state)
            }
        })

        let rlService = service.roomListService()
        self.roomListService = rlService
        let allRooms = try await rlService.allRooms()
        self.roomList = allRooms

        loadedRoomPages = 1
        let result = allRooms.entriesWithDynamicAdapters(
            pageSize: Self.roomListPageSize,
            listener: RoomListEntriesBridge { [weak self] updates in
                Task { @MainActor [weak self] in
                    await self?.applyRoomListUpdates(updates)
                }
            }
        )
        self.roomListController = result.controller()
        self.roomListEntriesHandle = result.entriesStream()
        _ = result.controller().setFilter(
            kind: .all(filters: [.nonLeft, .nonSpace, .deduplicateVersions])
        )

        await service.start()
    }

    private func applyRoomListUpdates(_ updates: [RoomListEntriesUpdate]) async {
        for update in updates {
            switch update {
            case .append(let values):
                rawRooms.append(contentsOf: values)
            case .clear:
                rawRooms.removeAll()
            case .pushFront(let value):
                rawRooms.insert(value, at: 0)
            case .pushBack(let value):
                rawRooms.append(value)
            case .popFront:
                if !rawRooms.isEmpty { rawRooms.removeFirst() }
            case .popBack:
                if !rawRooms.isEmpty { rawRooms.removeLast() }
            case .insert(let index, let value):
                let idx = min(Int(index), rawRooms.count)
                rawRooms.insert(value, at: idx)
            case .set(let index, let value):
                let idx = Int(index)
                if idx < rawRooms.count {
                    rawRooms[idx] = value
                }
            case .remove(let index):
                let idx = Int(index)
                if idx < rawRooms.count {
                    rawRooms.remove(at: idx)
                }
            case .truncate(let length):
                let len = min(Int(length), rawRooms.count)
                rawRooms = Array(rawRooms.prefix(len))
            case .reset(let values):
                rawRooms = values
            }
        }

        // Automatically expand pagination so accounts with >500 rooms still show every chat
        if rawRooms.count >= loadedRoomPages * Int(Self.roomListPageSize) {
            loadedRoomPages += 1
            roomListController?.addOnePage()
        }

        var joined: [RoomSummaryItem] = []
        var invites: [RoomSummaryItem] = []
        var updatedMap: [String: Room] = [:]

        for room in rawRooms {
            guard let info = try? await room.roomInfo() else { continue }
            if info.isSpace { continue }
            updatedMap[info.id] = room

            let latest = await room.latestEvent()
            let (preview, senderName, timestamp) = Self.extractLatestPreview(from: latest)

            let displayName = info.displayName
                ?? info.rawName
                ?? info.canonicalAlias
                ?? "Unbenannter Chat"

            let membership: RoomMembershipKind
            switch info.membership {
            case .joined:
                membership = .joined
            case .invited:
                membership = .invited
            case .left, .banned, .knocked:
                continue
            }

            let isWhatsAppBridgeRoom: Bool = {
                let memberCount = info.joinedMembersCount + info.invitedMembersCount
                guard memberCount <= 2 else { return false }
                let botID = EywaGuardPolicy.whatsappBotUserID.lowercased()
                if info.heroes.contains(where: { $0.userId.lowercased() == botID }) {
                    return true
                }
                if let inviterID = info.inviter?.userId.lowercased(), inviterID == botID {
                    return true
                }
                let lowerName = displayName.lowercased()
                return lowerName.contains("whatsapp bridge") || lowerName == "whatsappbot"
            }()

            let summary = RoomSummaryItem(
                id: info.id,
                name: displayName,
                avatarURL: info.avatarUrl,
                lastMessagePreview: preview,
                lastMessageSender: senderName,
                lastMessageTimestamp: timestamp,
                unreadNotifications: info.numUnreadNotifications,
                unreadHighlights: info.highlightCount,
                unreadMessages: info.numUnreadMessages,
                isDirect: info.isDirect || info.isDm,
                isEncrypted: info.encryptionState == .encrypted,
                isMuted: info.cachedUserDefinedNotificationMode == .mute,
                isWhatsAppBridgeRoom: isWhatsAppBridgeRoom,
                membership: membership,
                inviterName: info.inviter?.displayName ?? info.inviter?.userId
            )

            switch membership {
            case .joined:
                joined.append(summary)
            case .invited:
                invites.append(summary)
            }
        }

        roomMap = updatedMap
        onRoomsUpdated?(joined, invites)
    }

    func acceptInvite(roomID: String) async throws {
        guard let room = resolveRoom(roomID: roomID) else { throw MatrixServiceError.roomNotFound }
        try await room.join()
    }

    func declineInvite(roomID: String) async throws {
        guard let room = resolveRoom(roomID: roomID) else { throw MatrixServiceError.roomNotFound }
        try await room.leave()
    }

    // MARK: - Room Management

    func createRoom(
        name: String,
        topic: String?,
        isDirect: Bool,
        isEncrypted: Bool,
        invites: [String]
    ) async throws -> String {
        guard let client else { throw MatrixServiceError.notSignedIn }
        let params = CreateRoomParameters(
            name: name.isEmpty ? nil : name,
            topic: topic,
            isEncrypted: isEncrypted,
            isDirect: isDirect,
            visibility: .private,
            preset: isDirect ? .trustedPrivateChat : .privateChat,
            invite: invites.isEmpty ? nil : invites
        )
        return try await client.createRoom(request: params)
    }

    func fetchActiveRoomDetails() async throws -> (topic: String?, members: [RoomMemberItem], canKickMembers: Bool) {
        guard let room = activeRoom else { throw MatrixServiceError.roomNotFound }
        let info = try await room.roomInfo()
        let canKickMembers: Bool
        if !currentUserID.isEmpty, let powerLevels = try? await room.getPowerLevels() {
            canKickMembers = (try? powerLevels.canUserKick(userId: currentUserID)) ?? false
        } else {
            canKickMembers = false
        }
        let iterator = try await room.members()
        var items: [RoomMemberItem] = []
        while let chunk = iterator.nextChunk(chunkSize: 50), !chunk.isEmpty {
            for member in chunk {
                let label: String
                switch member.membership {
                case .join: label = "Beigetreten"
                case .invite: label = "Eingeladen"
                case .leave: continue
                case .ban: label = "Gesperrt"
                case .knock: label = "Anfrage"
                case .custom(let value): label = value
                }
                let isAdmin: Bool
                switch member.suggestedRoleForPowerLevel {
                case .creator, .administrator, .moderator:
                    isAdmin = true
                default:
                    isAdmin = false
                }
                items.append(
                    RoomMemberItem(
                        userID: member.userId,
                        displayName: member.displayName?.isEmpty == false ? member.displayName! : member.userId,
                        avatarURL: member.avatarUrl,
                        membershipLabel: label,
                        isAdminOrMod: isAdmin
                    )
                )
            }
        }
        items.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        return (info.topic, items, canKickMembers)
    }

    func updateActiveRoomName(_ name: String) async throws {
        guard let room = activeRoom else { throw MatrixServiceError.roomNotFound }
        try await room.setName(name: name)
    }

    func updateActiveRoomTopic(_ topic: String) async throws {
        guard let room = activeRoom else { throw MatrixServiceError.roomNotFound }
        try await room.setTopic(topic: topic)
    }

    func getRoomNotificationMode(roomID: String) async throws -> RoomNotificationMode? {
        guard let client else { throw MatrixServiceError.notSignedIn }
        let settings = await client.getNotificationSettings()
        return try await settings.getUserDefinedRoomNotificationMode(roomId: roomID)
    }

    func setRoomMuted(roomID: String, muted: Bool) async throws {
        guard let client else { throw MatrixServiceError.notSignedIn }
        let settings = await client.getNotificationSettings()
        if muted {
            try await settings.setRoomNotificationMode(roomId: roomID, mode: .mute)
        } else {
            do {
                try await settings.restoreDefaultRoomNotificationMode(roomId: roomID)
            } catch {
                try await settings.setRoomNotificationMode(roomId: roomID, mode: .allMessages)
            }
        }
    }

    func uploadActiveRoomAvatar(at fileURL: URL) async throws {
        guard let room = activeRoom else { throw MatrixServiceError.roomNotFound }
        let didAccess = fileURL.startAccessingSecurityScopedResource()
        defer { if didAccess { fileURL.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: fileURL)
        let mime = UTType(filenameExtension: fileURL.pathExtension)?.preferredMIMEType ?? "image/jpeg"
        try await room.uploadAvatar(mimeType: mime, data: data, mediaInfo: nil)
    }

    func inviteUserToActiveRoom(_ userID: String) async throws {
        guard let room = activeRoom else { throw MatrixServiceError.roomNotFound }
        try await room.inviteUserById(userId: userID)
    }

    func kickUserFromActiveRoom(_ userID: String) async throws {
        guard let room = activeRoom else { throw MatrixServiceError.roomNotFound }
        try await room.kickUser(userId: userID, reason: nil)
    }

    func inviteRecipientToActiveRoom(_ recipient: ChatRecipient) async throws {
        switch recipient {
        case .matrixID(let userID):
            try await inviteUserToActiveRoom(userID)
        case .phone(_, _, let normalizedPhone, _):
            // Resolve exact LID-based WhatsApp ghost MXID via mautrix-whatsapp before inviting
            let ghostMXID = try await resolveWhatsAppGhostMXID(phone: normalizedPhone)
            try await inviteUserToActiveRoom(ghostMXID)
        }
    }

    /// Starts a direct chat with a Matrix user or via the `mautrix-whatsapp` bridge for a phone number.
    /// Returns an immediately available room ID when created/found, or `nil` if the bridge will send an invite asynchronously.
    func startDirectChat(with recipient: ChatRecipient) async throws -> String? {
        switch recipient {
        case .matrixID(let userID):
            return try await createRoom(
                name: "",
                topic: nil,
                isDirect: true,
                isEncrypted: true,
                invites: [userID]
            )

        case .phone(_, _, let normalizedPhone, _):
            // Resolve LID-based ghost MXID first so we validate the phone number & detect existing DMs reliably
            let ghostMXID = try await resolveWhatsAppGhostMXID(phone: normalizedPhone)
            if let existingID = await findExistingDirectRoom(withUserID: ghostMXID) {
                return existingID
            }

            try await sendWhatsAppBotCommand("start-chat \(normalizedPhone)")

            // Give the bridge a moment to invite/open the portal room and auto-accept the invite
            for _ in 0..<12 {
                try? await Task.sleep(for: .milliseconds(500))
                if let roomID = await findAndAcceptInvitedOrJoinedDirectRoom(withUserID: ghostMXID) {
                    return roomID
                }
            }
            return nil
        }
    }

    /// Creates a group chat with the given recipients.
    /// When phone numbers are included, follows the `mautrix-whatsapp` `fnCreateGroup` flow:
    /// 1. Resolve each phone number via `resolve-identifier` to its `@whatsapp_lid-...:eywa.chat` ghost MXID.
    /// 2. Create a Matrix room inviting `@whatsappbot:eywa.chat` + all resolved ghosts/Matrix IDs.
    /// 3. Grant `@whatsappbot:eywa.chat` power level 100 and wait for bot join.
    /// 4. Send `!wa create-group` in the new room so the bridge creates & links the WhatsApp group (and enables E2EE).
    func createGroup(name: String, recipients: [ChatRecipient]) async throws -> String {
        var matrixIDs: [String] = []
        var phoneNumbers: [String] = []

        for recipient in recipients {
            switch recipient {
            case .matrixID(let id):
                matrixIDs.append(id)
            case .phone(_, _, let normalizedPhone, _):
                phoneNumbers.append(normalizedPhone)
            }
        }

        // Pure Matrix group (no WhatsApp phone numbers)
        if phoneNumbers.isEmpty {
            return try await createRoom(
                name: name,
                topic: nil,
                isDirect: false,
                isEncrypted: true,
                invites: matrixIDs
            )
        }

        // 1. Resolve all phone numbers sequentially on a shared bot timeline so replies never collide
        let resolvedGhostMXIDs = try await resolveWhatsAppGhostMXIDs(phones: phoneNumbers)

        // 2. Create Matrix room inviting the bridge bot + resolved ghosts (+ any Matrix IDs).
        // Created unencrypted initially so `!wa create-group` never hits a Megolm key race;
        // `mautrix-whatsapp` automatically enables `m.room.encryption` (`encryption.default: true`).
        let invites = [EywaGuardPolicy.whatsappBotUserID] + resolvedGhostMXIDs + matrixIDs
        let newRoomID = try await createRoom(
            name: name,
            topic: nil,
            isDirect: false,
            isEncrypted: false,
            invites: invites
        )

        // 3. Wait for room availability, grant bot PL 100, and wait briefly for bot join
        var createdRoom: Room?
        for _ in 0..<12 {
            if let r = resolveRoom(roomID: newRoomID) {
                createdRoom = r
                break
            }
            try? await Task.sleep(for: .milliseconds(300))
        }

        if let createdRoom {
            try? await createdRoom.updatePowerLevelsForUsers(updates: [
                UserPowerLevelUpdate(userId: EywaGuardPolicy.whatsappBotUserID, powerLevel: 100)
            ])

            // Wait for @whatsappbot:eywa.chat to join (typically < 1s)
            for _ in 0..<12 {
                if await isUserJoined(EywaGuardPolicy.whatsappBotUserID, in: createdRoom) {
                    break
                }
                try? await Task.sleep(for: .milliseconds(350))
            }

            // 4. Trigger WhatsApp group creation & portal linking
            let timeline = try await createdRoom.timeline()
            _ = try await timeline.send(msg: messageEventContentFromMarkdown(md: "!wa create-group"))
        }

        return newRoomID
    }

    /// Sends `resolve-identifier <phone>` to `@whatsappbot:eywa.chat` and parses the returned
    /// Ghost MXID (e.g. `@whatsapp_lid-123456789:eywa.chat`).
    private func resolveWhatsAppGhostMXID(phone: String) async throws -> String {
        let resolved = try await resolveWhatsAppGhostMXIDs(phones: [phone])
        guard let first = resolved.first else {
            throw MatrixServiceError.bridgeResolutionFailed(
                "Die Nummer \(phone) konnte nicht über die WhatsApp Bridge aufgelöst werden."
            )
        }
        return first
    }

    /// Resolves one or more phone numbers sequentially via `@whatsappbot:eywa.chat`,
    /// tracking already-seen bot event IDs so consecutive resolutions never read a previous reply.
    private func resolveWhatsAppGhostMXIDs(phones: [String]) async throws -> [String] {
        guard let client else { throw MatrixServiceError.notSignedIn }
        let botRoom = try await ensureWhatsAppBotRoom(client: client)
        let timeline = try await botRoom.timeline()

        final class Collector {
            var items: [TimelineItem] = []
        }
        let collector = Collector()
        let handle = await timeline.addListener(listener: TimelineListenerBridge { diffs in
            Task { @MainActor in
                Self.applyDiffs(diffs, to: &collector.items)
            }
        })
        defer { handle.cancel() }

        // Allow initial cached timeline items to arrive before snapshotting existing bot replies
        try? await Task.sleep(for: .milliseconds(200))

        let botID = EywaGuardPolicy.whatsappBotUserID.lowercased()
        var consumedBotEventKeys: Set<String> = []
        for item in collector.items {
            if let event = item.asEvent(), event.sender.lowercased() == botID {
                consumedBotEventKeys.insert(Self.timelineEventKey(event, fallback: item.uniqueId().id))
            }
        }

        var resolvedMXIDs: [String] = []
        for phone in phones {
            // Snapshot any additional bot replies that arrived before we send the next command
            for item in collector.items {
                if let event = item.asEvent(), event.sender.lowercased() == botID {
                    consumedBotEventKeys.insert(Self.timelineEventKey(event, fallback: item.uniqueId().id))
                }
            }

            let commandText = "resolve-identifier \(phone)"
            _ = try await timeline.send(msg: messageEventContentFromMarkdown(md: commandText))

            var matchedMXID: String?
            for _ in 0..<28 {
                try? await Task.sleep(for: .milliseconds(350))

                // Find the index of our just-sent command (if already echoed in the timeline)
                let commandIndex = collector.items.lastIndex { item in
                    guard let event = item.asEvent(), event.isOwn else { return false }
                    return Self.extractPlainBody(from: event.content) == commandText
                }

                let startIndex = commandIndex.map { $0 + 1 } ?? 0
                guard startIndex < collector.items.count else { continue }

                for item in collector.items[startIndex...] {
                    guard let event = item.asEvent(),
                          event.sender.lowercased() == botID
                    else { continue }

                    let key = Self.timelineEventKey(event, fallback: item.uniqueId().id)
                    guard !consumedBotEventKeys.contains(key) else { continue }

                    let rawJSON = event.lazyProvider.latestJson() ?? ""
                    let bodyText = Self.extractPlainBody(from: event.content) ?? ""
                    let combined = "\(bodyText)\n\(rawJSON)"

                    if let mxid = Self.extractWhatsAppGhostMXID(from: combined) {
                        consumedBotEventKeys.insert(key)
                        matchedMXID = mxid
                        break
                    }

                    let lower = bodyText.lowercased()
                    if lower.contains("not on whatsapp")
                        || lower.contains("didn't find")
                        || lower.contains("not found")
                        || lower.contains("failed")
                        || lower.contains("invalid")
                    {
                        consumedBotEventKeys.insert(key)
                        throw MatrixServiceError.bridgeResolutionFailed(
                            "Die Nummer \(phone) wurde bei WhatsApp nicht gefunden."
                        )
                    }
                }

                if matchedMXID != nil { break }
            }

            guard let mxid = matchedMXID else {
                throw MatrixServiceError.bridgeResolutionFailed(
                    "Die WhatsApp Bridge hat nicht rechtzeitig auf \(phone) geantwortet. Prüfe das Bridge-Log in den Einstellungen."
                )
            }

            if !resolvedMXIDs.contains(mxid) {
                resolvedMXIDs.append(mxid)
            }
        }

        return resolvedMXIDs
    }

    private static func timelineEventKey(_ event: EventTimelineItem, fallback: String) -> String {
        switch event.eventOrTransactionId {
        case .eventId(let eid): return "e:\(eid)"
        case .transactionId(let tid): return "t:\(tid):\(fallback)"
        }
    }

    private func isUserJoined(_ userID: String, in room: Room) async -> Bool {
        let lower = userID.lowercased()
        guard let iterator = try? await room.members() else { return false }
        while let chunk = iterator.nextChunk(chunkSize: 50), !chunk.isEmpty {
            if chunk.contains(where: { $0.userId.lowercased() == lower && $0.membership == .join }) {
                return true
            }
        }
        return false
    }

    private nonisolated static func extractWhatsAppGhostMXID(from text: String) -> String? {
        let pattern = #"@whatsapp_[A-Za-z0-9._=\-]+:eywa\.chat"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              let swiftRange = Range(match.range, in: text)
        else { return nil }
        return String(text[swiftRange])
    }

    private static func extractPlainBody(from content: TimelineItemContent) -> String? {
        guard case .msgLike(let msgLike) = content,
              case .message(let msg) = msgLike.kind
        else { return nil }
        return msg.body
    }

    private func sendWhatsAppBotCommand(_ command: String) async throws {
        guard let client else { throw MatrixServiceError.notSignedIn }
        let botRoom = try await ensureWhatsAppBotRoom(client: client)
        let timeline = try await botRoom.timeline()
        let content = messageEventContentFromMarkdown(md: command)
        _ = try await timeline.send(msg: content)
    }

    private func ensureWhatsAppBotRoom(client: Client) async throws -> Room {
        if let existingID = await findExistingDirectRoom(withUserID: EywaGuardPolicy.whatsappBotUserID),
           let room = resolveRoom(roomID: existingID)
        {
            return room
        }

        let newRoomID = try await createRoom(
            name: "",
            topic: nil,
            isDirect: true,
            isEncrypted: true,
            invites: [EywaGuardPolicy.whatsappBotUserID]
        )

        // Mute the technical bridge room immediately so it never triggers push notifications
        try? await setRoomMuted(roomID: newRoomID, muted: true)

        for _ in 0..<10 {
            if let room = resolveRoom(roomID: newRoomID) {
                return room
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
        throw MatrixServiceError.roomNotFound
    }

    private func findExistingDirectRoom(withUserID targetUserID: String) async -> String? {
        let lowerTarget = targetUserID.lowercased()
        for (roomID, room) in roomMap {
            guard let info = try? await room.roomInfo(),
                  info.membership == .joined,
                  info.joinedMembersCount + info.invitedMembersCount <= 2
            else { continue }

            if info.heroes.contains(where: { $0.userId.lowercased() == lowerTarget }) {
                return roomID
            }
            if let iterator = try? await room.members(),
               let chunk = iterator.nextChunk(chunkSize: 10),
               chunk.contains(where: { $0.userId.lowercased() == lowerTarget })
            {
                return roomID
            }
        }
        return nil
    }

    private func findAndAcceptInvitedOrJoinedDirectRoom(withUserID targetUserID: String) async -> String? {
        let lowerTarget = targetUserID.lowercased()
        for (roomID, room) in roomMap {
            guard let info = try? await room.roomInfo() else { continue }
            guard info.joinedMembersCount + info.invitedMembersCount <= 3 else { continue }

            let matchesHero = info.heroes.contains(where: { $0.userId.lowercased() == lowerTarget })
            let matchesInviter = info.inviter?.userId.lowercased() == lowerTarget
            guard matchesHero || matchesInviter else { continue }

            if info.membership == .invited {
                try? await room.join()
                return roomID
            } else if info.membership == .joined {
                return roomID
            }
        }
        return nil
    }

    /// Loads recent messages from the WhatsApp Bridge management room as log entries
    /// without altering the currently open chat timeline.
    func fetchBridgeLogEntries(roomID: String) async throws -> [BridgeLogEntry] {
        guard let room = resolveRoom(roomID: roomID) else { return [] }
        let timeline = try await room.timeline()

        final class Collector {
            var items: [TimelineItem] = []
        }
        let collector = Collector()

        let handle = await timeline.addListener(listener: TimelineListenerBridge { diffs in
            Task { @MainActor in
                Self.applyDiffs(diffs, to: &collector.items)
            }
        })
        defer { handle.cancel() }

        _ = try? await timeline.paginateBackwards(numEvents: 40)
        try? await Task.sleep(for: .milliseconds(350))

        var entries: [BridgeLogEntry] = []
        for item in collector.items {
            guard let mapped = mapTimelineItem(item),
                  case .event(let ev) = mapped.kind
            else { continue }

            let text: String
            switch ev.content {
            case .text(let body, _), .emote(let body, _), .notice(let body, _):
                text = body
            case .state(let desc):
                text = desc
            case .unableToDecrypt:
                text = "[Nicht entschlüsselbar]"
            case .redacted:
                text = "[Gelöscht]"
            case .image(let d), .video(let d), .audio(let d), .sticker(let d), .file(let d):
                text = d.body
            case .poll(let p):
                text = p.question
            case .unsupported(let desc):
                text = desc
            }

            entries.append(
                BridgeLogEntry(
                    id: ev.id,
                    timestamp: ev.timestamp,
                    senderName: ev.isOwn ? "Du" : ev.senderDisplayName,
                    message: text,
                    isOwn: ev.isOwn
                )
            )
        }

        return entries.reversed()
    }

    func leaveActiveRoom() async throws {
        guard let room = activeRoom else { throw MatrixServiceError.roomNotFound }
        try await room.leave()
        detachActiveTimeline()
    }

    // MARK: - Room Timeline

    func openRoom(roomID: String) async throws {
        detachActiveTimeline()
        guard let room = resolveRoom(roomID: roomID) else {
            throw MatrixServiceError.roomNotFound
        }

        activeRoomID = roomID
        activeRoom = room
        rawTimelineItems = []

        if let rlService = roomListService {
            try? await rlService.setRoomSubscriptions(roomIds: [roomID])
        }

        let timeline = try await room.timeline()
        activeTimeline = timeline

        activeTimelineHandle = await timeline.addListener(
            listener: TimelineListenerBridge { [weak self] diffs in
                Task { @MainActor [weak self] in
                    self?.applyTimelineDiffs(diffs, roomID: roomID)
                }
            }
        )

        activeTypingHandle = room.subscribeToTypingNotifications(
            listener: TypingListenerBridge { [weak self] userIDs in
                Task { @MainActor [weak self] in
                    await self?.handleTypingUsers(userIDs, roomID: roomID)
                }
            }
        )
    }

    func detachActiveTimeline() {
        detachActiveThread()
        activeTimelineHandle?.cancel()
        activeTimelineHandle = nil
        activeTypingHandle?.cancel()
        activeTypingHandle = nil
        activeTimeline = nil
        activeRoom = nil
        activeRoomID = nil
        rawTimelineItems = []
    }

    func openThread(rootEventID: String) async throws {
        detachActiveThread()
        guard let room = activeRoom else { throw MatrixServiceError.roomNotFound }
        activeThreadRootID = rootEventID
        rawThreadItems = []

        let config = TimelineConfiguration(
            focus: .thread(rootEventId: rootEventID),
            filter: .all,
            internalIdPrefix: "thread-\(rootEventID)",
            dateDividerMode: .daily,
            trackReadReceipts: .disabled,
            reportUtds: false
        )
        let timeline = try await room.timelineWithConfiguration(configuration: config)
        activeThreadTimeline = timeline
        activeThreadHandle = await timeline.addListener(
            listener: TimelineListenerBridge { [weak self] diffs in
                Task { @MainActor [weak self] in
                    self?.applyThreadDiffs(diffs, rootEventID: rootEventID)
                }
            }
        )
    }

    func detachActiveThread() {
        activeThreadHandle?.cancel()
        activeThreadHandle = nil
        activeThreadTimeline = nil
        activeThreadRootID = nil
        rawThreadItems = []
    }

    func sendThreadText(_ text: String) async throws {
        guard let timeline = activeThreadTimeline else { throw MatrixServiceError.timelineNotReady }
        let content = messageEventContentFromMarkdown(md: text)
        _ = try await timeline.send(msg: content)
    }

    private func applyThreadDiffs(_ diffs: [TimelineDiff], rootEventID: String) {
        guard activeThreadRootID == rootEventID else { return }
        Self.applyDiffs(diffs, to: &rawThreadItems)
        let entries = rawThreadItems.compactMap { mapTimelineItem($0) }
        onThreadTimelineUpdated?(rootEventID, entries)
    }

    func refreshTimelineShields() {
        guard let roomID = activeRoomID else { return }
        emitMappedTimeline(for: roomID)
    }

    private func applyTimelineDiffs(_ diffs: [TimelineDiff], roomID: String) {
        guard activeRoomID == roomID else { return }
        Self.applyDiffs(diffs, to: &rawTimelineItems)
        emitMappedTimeline(for: roomID)
    }

    private static func applyDiffs(_ diffs: [TimelineDiff], to items: inout [TimelineItem]) {
        for diff in diffs {
            switch diff {
            case .append(let values):
                items.append(contentsOf: values)
            case .clear:
                items.removeAll()
            case .pushFront(let value):
                items.insert(value, at: 0)
            case .pushBack(let value):
                items.append(value)
            case .popFront:
                if !items.isEmpty { items.removeFirst() }
            case .popBack:
                if !items.isEmpty { items.removeLast() }
            case .insert(let index, let value):
                let idx = min(Int(index), items.count)
                items.insert(value, at: idx)
            case .set(let index, let value):
                let idx = Int(index)
                if idx < items.count {
                    items[idx] = value
                }
            case .remove(let index):
                let idx = Int(index)
                if idx < items.count {
                    items.remove(at: idx)
                }
            case .truncate(let length):
                let len = min(Int(length), items.count)
                items = Array(items.prefix(len))
            case .reset(let values):
                items = values
            }
        }
    }

    private func emitMappedTimeline(for roomID: String) {
        let entries = rawTimelineItems.compactMap { mapTimelineItem($0) }
        onTimelineUpdated?(roomID, entries)
    }

    private func handleTypingUsers(_ userIDs: [String], roomID: String) async {
        guard activeRoomID == roomID, let room = activeRoom else { return }
        let filtered = userIDs.filter { $0 != currentUserID }
        var names: [String] = []
        for uid in filtered {
            if let display = try? await room.memberDisplayName(userId: uid), !display.isEmpty {
                names.append(display)
            } else {
                names.append(uid)
            }
        }
        onTypingUsersUpdated?(roomID, names)
    }

    // MARK: - Actions (Send, Reply, Edit, Redact, React, Paginate, Typing, Read)

    func paginateBackwards(numEvents: UInt16 = 30) async throws -> Bool {
        guard let timeline = activeTimeline else { throw MatrixServiceError.timelineNotReady }
        return try await timeline.paginateBackwards(numEvents: numEvents)
    }

    func sendText(_ text: String, replyToEventID: String?) async throws {
        guard let timeline = activeTimeline else { throw MatrixServiceError.timelineNotReady }
        let content = messageEventContentFromMarkdown(md: text)
        if let replyToEventID {
            _ = try await timeline.sendReply(msg: content, eventId: replyToEventID)
        } else {
            _ = try await timeline.send(msg: content)
        }
    }

    func editText(eventID: String, newText: String) async throws {
        guard let timeline = activeTimeline else { throw MatrixServiceError.timelineNotReady }
        let content = messageEventContentFromMarkdown(md: newText)
        try await timeline.edit(
            eventOrTransactionId: .eventId(eventId: eventID),
            newContent: .roomMessage(content: content)
        )
    }

    func redact(eventID: String) async throws {
        guard let timeline = activeTimeline else { throw MatrixServiceError.timelineNotReady }
        try await timeline.redactEvent(
            eventOrTransactionId: .eventId(eventId: eventID),
            reason: nil
        )
    }

    func toggleReaction(eventID: String, key: String) async throws {
        guard let timeline = activeTimeline else { throw MatrixServiceError.timelineNotReady }
        _ = try await timeline.toggleReaction(
            itemId: .eventId(eventId: eventID),
            key: key
        )
    }

    func createPoll(question: String, answers: [String], isDisclosed: Bool) async throws {
        guard let timeline = activeTimeline else { throw MatrixServiceError.timelineNotReady }
        try await timeline.createPoll(
            question: question,
            answers: answers,
            maxSelections: 1,
            pollKind: isDisclosed ? .disclosed : .undisclosed
        )
    }

    func votePoll(pollEventID: String, answerID: String) async throws {
        guard let timeline = activeTimeline else { throw MatrixServiceError.timelineNotReady }
        try await timeline.sendPollResponse(
            pollStartEventId: pollEventID,
            answers: [answerID]
        )
    }

    func endPoll(pollEventID: String, fallbackText: String) async throws {
        guard let timeline = activeTimeline else { throw MatrixServiceError.timelineNotReady }
        try await timeline.endPoll(
            pollStartEventId: pollEventID,
            text: fallbackText
        )
    }

    func sendFile(at fileURL: URL) async throws {
        guard let timeline = activeTimeline else { throw MatrixServiceError.timelineNotReady }

        let didAccess = fileURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess { fileURL.stopAccessingSecurityScopedResource() }
        }

        let data = try Data(contentsOf: fileURL)
        let filename = fileURL.lastPathComponent
        let ext = fileURL.pathExtension
        let utType = UTType(filenameExtension: ext)
        let rawMimeType = utType?.preferredMIMEType ?? "application/octet-stream"
        let mimeType: String = {
            switch rawMimeType.lowercased() {
            case "audio/m4a", "audio/x-m4a":
                return "audio/mp4"
            default:
                return rawMimeType
            }
        }()
        let uploadFilename = (ext.lowercased() == "m4a")
            ? ((filename as NSString).deletingPathExtension + ".mp4")
            : filename

        let params = UploadParameters(
            source: .data(bytes: data, filename: uploadFilename),
            caption: nil,
            formattedCaption: nil,
            mentions: nil,
            inReplyTo: nil,
            extraContentJson: nil
        )

        if let utType, utType.conforms(to: .image) {
            let info = ImageInfo(
                height: nil,
                width: nil,
                mimetype: mimeType,
                size: UInt64(data.count),
                thumbnailInfo: nil,
                thumbnailSource: nil,
                blurhash: nil,
                isAnimated: utType.conforms(to: .gif) ? true : nil
            )
            let handle = try timeline.sendImage(params: params, thumbnailSource: nil, imageInfo: info)
            try await handle.join()
        } else if let utType, utType.conforms(to: .movie) || utType.conforms(to: .video) {
            let info = VideoInfo(
                duration: nil,
                height: nil,
                width: nil,
                mimetype: mimeType,
                size: UInt64(data.count),
                thumbnailInfo: nil,
                thumbnailSource: nil,
                blurhash: nil,
                circle: false
            )
            let handle = try timeline.sendVideo(params: params, thumbnailSource: nil, videoInfo: info)
            try await handle.join()
        } else if let utType, utType.conforms(to: .audio) {
            let info = AudioInfo(
                duration: nil,
                size: UInt64(data.count),
                mimetype: mimeType
            )
            let handle = try timeline.sendAudio(params: params, audioInfo: info)
            try await handle.join()
        } else {
            let info = FileInfo(
                mimetype: mimeType,
                size: UInt64(data.count),
                thumbnailInfo: nil,
                thumbnailSource: nil
            )
            let handle = try timeline.sendFile(params: params, fileInfo: info)
            try await handle.join()
        }
    }

    func sendVoiceMessage(fileURL: URL, duration: TimeInterval, waveform: [Float]) async throws {
        guard let timeline = activeTimeline else { throw MatrixServiceError.timelineNotReady }
        let data = try Data(contentsOf: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        // Use `.mp4` filename + explicit `audio/mp4` MIME type so neither `mime_guess` nor
        // `mautrix-whatsapp` sees `audio/m4a` / `audio/x-m4a` (which the bridge rejects).
        let params = UploadParameters(
            source: .data(bytes: data, filename: "voice-message.mp4"),
            caption: nil,
            formattedCaption: nil,
            mentions: nil,
            inReplyTo: nil,
            extraContentJson: nil
        )
        let info = AudioInfo(
            duration: duration,
            size: UInt64(data.count),
            mimetype: "audio/mp4"
        )
        let handle = try timeline.sendVoiceMessage(params: params, audioInfo: info, waveform: waveform)
        try await handle.join()
    }

    func sendGIF(_ item: GIFSearchResult) async throws {
        guard let timeline = activeTimeline else { throw MatrixServiceError.timelineNotReady }
        let service = GIFSearchService()
        let data = try await service.downloadMedia(from: item.mediaURL)

        if item.isMP4 {
            let params = UploadParameters(
                source: .data(bytes: data, filename: "\(item.id).mp4"),
                caption: nil,
                formattedCaption: nil,
                mentions: nil,
                inReplyTo: nil,
                extraContentJson: #"{"info":{"fi.mau.gif":true}}"#
            )
            let info = VideoInfo(
                duration: nil,
                height: UInt64(item.height),
                width: UInt64(item.width),
                mimetype: "video/mp4",
                size: UInt64(data.count),
                thumbnailInfo: nil,
                thumbnailSource: nil,
                blurhash: nil,
                circle: false
            )
            let handle = try timeline.sendVideo(params: params, thumbnailSource: nil, videoInfo: info)
            try await handle.join()
        } else {
            let params = UploadParameters(
                source: .data(bytes: data, filename: "\(item.id).gif"),
                caption: nil,
                formattedCaption: nil,
                mentions: nil,
                inReplyTo: nil,
                extraContentJson: nil
            )
            let info = ImageInfo(
                height: UInt64(item.height),
                width: UInt64(item.width),
                mimetype: "image/gif",
                size: UInt64(data.count),
                thumbnailInfo: nil,
                thumbnailSource: nil,
                blurhash: nil,
                isAnimated: true
            )
            let handle = try timeline.sendImage(params: params, thumbnailSource: nil, imageInfo: info)
            try await handle.join()
        }
    }

    func sendSticker(data: Data, label: String) async throws {
        guard let timeline = activeTimeline else { throw MatrixServiceError.timelineNotReady }
        let params = UploadParameters(
            source: .data(bytes: data, filename: "sticker-\(label.lowercased()).png"),
            caption: nil,
            formattedCaption: nil,
            mentions: nil,
            inReplyTo: nil,
            extraContentJson: nil
        )
        let info = ImageInfo(
            height: 512,
            width: 512,
            mimetype: "image/png",
            size: UInt64(data.count),
            thumbnailInfo: nil,
            thumbnailSource: nil,
            blurhash: nil,
            isAnimated: false
        )
        let handle = try timeline.sendImage(params: params, thumbnailSource: nil, imageInfo: info)
        try await handle.join()
    }

    func setTyping(_ isTyping: Bool) async {
        try? await activeRoom?.typingNotice(isTyping: isTyping)
    }

    func markActiveRoomAsRead() async {
        try? await activeTimeline?.markAsRead(receiptType: .read)
    }

    // MARK: - Media Download

    func loadAvatarData(mxcURL: String) async throws -> Data {
        guard let client else { throw MatrixServiceError.notSignedIn }
        let source = try MediaSource.fromUrl(url: mxcURL)
        if let cached = try? await client.getCachedMediaThumbnail(
            mediaSource: source,
            width: 128,
            height: 128,
            animated: false
        ) {
            return cached
        }
        return try await client.getMediaThumbnail(
            mediaSource: source,
            width: 128,
            height: 128,
            animated: false
        )
    }

    func loadMedia(descriptor: MediaDescriptor) async throws -> (data: Data?, fileURL: URL) {
        guard let client else { throw MatrixServiceError.notSignedIn }
        let source: MediaSource
        if let stored = mediaSources[descriptor.cacheKey] {
            source = stored
        } else {
            source = try MediaSource.fromUrl(url: descriptor.cacheKey)
        }

        let mimeType = descriptor.mimeType ?? "application/octet-stream"
        let handle = try await client.getMediaFile(
            mediaSource: source,
            filename: descriptor.filename,
            mimeType: mimeType,
            useCache: true,
            tempDir: mediaTempDirectory.path,
            progressWatcher: nil
        )
        mediaFileHandles[descriptor.cacheKey] = handle
        let path = try handle.path()
        let fileURL = URL(fileURLWithPath: path)

        let shouldLoadIntoMemory = mimeType.hasPrefix("image/")
        let data = shouldLoadIntoMemory ? (try? Data(contentsOf: fileURL)) : nil
        return (data, fileURL)
    }

    // MARK: - Mapping Helpers

    private func resolveRoom(roomID: String) -> Room? {
        if let room = roomMap[roomID] { return room }
        if let room = try? roomListService?.room(roomId: roomID) { return room }
        return try? client?.getRoom(roomId: roomID)
    }

    private func mapTimelineItem(_ item: TimelineItem) -> TimelineEntry? {
        let uniqueID = item.uniqueId().id

        if let virtual = item.asVirtual() {
            switch virtual {
            case .dateDivider(let ts):
                let date = Date(timeIntervalSince1970: TimeInterval(ts) / 1000.0)
                return TimelineEntry(id: uniqueID, kind: .dateDivider(date))
            case .readMarker:
                return TimelineEntry(id: uniqueID, kind: .readMarker)
            case .timelineStart:
                return nil
            }
        }

        guard let event = item.asEvent() else { return nil }

        let eventID: String?
        let transactionID: String?
        switch event.eventOrTransactionId {
        case .eventId(let eid):
            eventID = eid
            transactionID = nil
        case .transactionId(let tid):
            eventID = nil
            transactionID = tid
        }

        let (senderName, senderAvatar) = Self.extractProfile(event.senderProfile, fallback: event.sender)
        let timestamp = Date(timeIntervalSince1970: TimeInterval(event.timestamp) / 1000.0)

        let rawJSON = event.lazyProvider.latestJson()
        let (contentKind, isEdited, replyTo, threadRoot, threadSummary) = mapTimelineContent(
            event.content,
            rawJSON: rawJSON
        )

        let rawShield = Self.mapShieldState(
            event.lazyProvider.getShields(strict: strictSecurityMode),
            isUTD: {
                if case .unableToDecrypt = contentKind { return true }
                return false
            }()
        )
        let evaluatedShield = EywaGuardPolicy.evaluateShield(
            rawKind: rawShield,
            senderID: event.sender,
            strictSecurityMode: strictSecurityMode
        )

        let sendState: MessageSendState = {
            switch event.localSendState {
            case .none:
                return .sent
            case .notSentYet:
                return .sending
            case .sendingFailed:
                return .failed("Senden fehlgeschlagen")
            case .sent:
                return .sent
            }
        }()

        let reactions = event.reactions.map { reaction in
            ReactionItem(
                key: reaction.key,
                count: reaction.senders.count,
                includesOwnUser: reaction.senders.contains(where: { $0.senderId == currentUserID })
            )
        }

        let readBy = event.readReceipts.keys.filter { $0 != currentUserID }

        let mappedEvent = TimelineEventItem(
            id: uniqueID,
            eventID: eventID,
            transactionID: transactionID,
            senderID: event.sender,
            senderDisplayName: senderName,
            senderAvatarURL: senderAvatar,
            isOwn: event.isOwn,
            timestamp: timestamp,
            content: contentKind,
            reactions: reactions,
            replyTo: replyTo,
            isEdited: isEdited,
            sendState: sendState,
            shield: evaluatedShield,
            readByNames: readBy,
            threadRootEventID: threadRoot,
            threadSummary: threadSummary
        )
        return TimelineEntry(id: uniqueID, kind: .event(mappedEvent))
    }

    private func mapTimelineContent(
        _ content: TimelineItemContent,
        rawJSON: String?
    ) -> (TimelineContentKind, Bool, ReplyPreview?, String?, ThreadSummaryInfo?) {
        switch content {
        case .msgLike(let msgLike):
            let reply = Self.mapReply(msgLike.inReplyTo)
            let threadRoot = msgLike.threadRoot
            let threadSummary = Self.mapThreadSummary(msgLike.threadSummary)
            switch msgLike.kind {
            case .message(let msg):
                let kind = mapMessageType(msg.msgType, body: msg.body, rawJSON: rawJSON)
                return (kind, msg.isEdited, reply, threadRoot, threadSummary)
            case .sticker(let body, let info, let source):
                let key = registerMediaSource(source)
                let desc = MediaDescriptor(
                    body: body,
                    filename: nil,
                    mimeType: info.mimetype ?? "image/webp",
                    width: info.width.map(Int.init),
                    height: info.height.map(Int.init),
                    size: info.size,
                    durationMs: nil,
                    waveform: [],
                    cacheKey: key,
                    isGIF: info.isAnimated ?? true,
                    isVoice: false
                )
                return (.sticker(desc), false, reply, threadRoot, threadSummary)
            case .poll(let question, let kind, let maxSelections, let answers, let votes, let endTime, let hasBeenEdited):
                var counts: [String: Int] = [:]
                var ownVotes: Set<String> = []
                for (answerID, voters) in votes {
                    counts[answerID] = voters.count
                    if voters.contains(currentUserID) {
                        ownVotes.insert(answerID)
                    }
                }
                let options = answers.map { ans in
                    PollOptionItem(
                        id: ans.id,
                        text: ans.text,
                        voteCount: counts[ans.id] ?? 0,
                        isOwnVote: ownVotes.contains(ans.id)
                    )
                }
                let totalVotes = counts.values.reduce(0, +)
                let poll = PollItem(
                    question: question,
                    options: options,
                    totalVotes: totalVotes,
                    isDisclosed: kind == .disclosed,
                    hasEnded: endTime != nil,
                    maxSelections: Int(maxSelections)
                )
                return (.poll(poll), hasBeenEdited, reply, threadRoot, threadSummary)
            case .redacted:
                return (.redacted, false, nil, nil, nil)
            case .unableToDecrypt:
                return (.unableToDecrypt, false, reply, threadRoot, threadSummary)
            case .liveLocation:
                return (.notice(body: "📍 Live-Standort geteilt", html: nil), false, reply, threadRoot, threadSummary)
            case .other:
                return (.unsupported("Nicht unterstützte Nachricht"), false, reply, threadRoot, threadSummary)
            }

        case .roomMembership(let userId, let displayName, let change, _):
            let name = displayName ?? userId
            let text: String
            switch change {
            case .joined: text = "\(name) ist beigetreten"
            case .left: text = "\(name) hat den Chat verlassen"
            case .invited: text = "\(name) wurde eingeladen"
            case .banned: text = "\(name) wurde gesperrt"
            case .kicked: text = "\(name) wurde entfernt"
            default: text = "\(name) (Mitgliedschaft geändert)"
            }
            return (.state(text), false, nil, nil, nil)

        case .profileChange(let displayName, let prevDisplayName, _, _):
            if let displayName, displayName != prevDisplayName {
                return (.state("\(prevDisplayName ?? "Jemand") heißt jetzt \(displayName)"), false, nil, nil, nil)
            }
            return (.state("Profilbild geändert"), false, nil, nil, nil)

        case .callInvite, .rtcNotification:
            return (.state("Anruf-Ereignis"), false, nil, nil, nil)

        case .state:
            return (.state("Raum-Einstellung aktualisiert"), false, nil, nil, nil)

        case .failedToParseMessageLike, .failedToParseState:
            return (.unsupported("Nachricht konnte nicht gelesen werden"), false, nil, nil, nil)
        }
    }

    private static func mapThreadSummary(_ summary: ThreadSummary?) -> ThreadSummaryInfo? {
        guard let summary else { return nil }
        let count = summary.numReplies()
        guard count > 0 else { return nil }
        switch summary.latestEvent() {
        case .ready(let content, let sender, let profile, _, _):
            let (name, _) = extractProfile(profile, fallback: sender)
            return ThreadSummaryInfo(
                replyCount: count,
                latestSenderName: name,
                latestBody: previewText(from: content)
            )
        default:
            return ThreadSummaryInfo(replyCount: count, latestSenderName: nil, latestBody: nil)
        }
    }

    private func mapMessageType(
        _ msgType: MessageType,
        body: String,
        rawJSON: String?
    ) -> TimelineContentKind {
        switch msgType {
        case .text(let content):
            return .text(body: content.body, html: content.formatted?.body)
        case .emote(let content):
            return .emote(body: content.body, html: content.formatted?.body)
        case .notice(let content):
            return .notice(body: content.body, html: content.formatted?.body)
        case .image(let content):
            let key = registerMediaSource(content.source)
            let mime = content.info?.mimetype
            let isAnimated = (content.info?.isAnimated ?? false) || (mime == "image/gif")
            let desc = MediaDescriptor(
                body: content.caption ?? content.filename,
                filename: content.filename,
                mimeType: mime ?? "image/jpeg",
                width: content.info?.width.map(Int.init),
                height: content.info?.height.map(Int.init),
                size: content.info?.size,
                durationMs: nil,
                waveform: [],
                cacheKey: key,
                isGIF: isAnimated,
                isVoice: false
            )
            return .image(desc)
        case .video(let content):
            let key = registerMediaSource(content.source)
            let isGIF = Self.isGIFVideo(rawJSON: rawJSON, filename: content.filename)
            let durationMs = content.info?.duration.map { UInt64($0 * 1000.0) }
            let desc = MediaDescriptor(
                body: content.caption ?? content.filename,
                filename: content.filename,
                mimeType: content.info?.mimetype ?? "video/mp4",
                width: content.info?.width.map(Int.init),
                height: content.info?.height.map(Int.init),
                size: content.info?.size,
                durationMs: durationMs,
                waveform: [],
                cacheKey: key,
                isGIF: isGIF,
                isVoice: false
            )
            return .video(desc)
        case .audio(let content):
            let key = registerMediaSource(content.source)
            let durationMs = content.info?.duration.map { UInt64($0 * 1000.0) }
                ?? content.audio.map { UInt64($0.duration * 1000.0) }
            let waveform = (content.audio?.waveform ?? []).map { Float($0) / 1024.0 }
            let desc = MediaDescriptor(
                body: content.caption ?? content.filename,
                filename: content.filename,
                mimeType: content.info?.mimetype ?? "audio/ogg",
                width: nil,
                height: nil,
                size: content.info?.size,
                durationMs: durationMs,
                waveform: waveform,
                cacheKey: key,
                isGIF: false,
                isVoice: content.voice != nil
            )
            return .audio(desc)
        case .file(let content):
            let key = registerMediaSource(content.source)
            let desc = MediaDescriptor(
                body: content.caption ?? content.filename,
                filename: content.filename,
                mimeType: content.info?.mimetype ?? "application/octet-stream",
                width: nil,
                height: nil,
                size: content.info?.size,
                durationMs: nil,
                waveform: [],
                cacheKey: key,
                isGIF: false,
                isVoice: false
            )
            return .file(desc)
        case .location(let content):
            return .notice(body: "📍 \(content.body)", html: nil)
        case .gallery:
            return .notice(body: "🖼️ Galerie", html: nil)
        case .other(_, let fallbackBody):
            return .text(body: fallbackBody.isEmpty ? body : fallbackBody, html: nil)
        }
    }

    private func registerMediaSource(_ source: MediaSource) -> String {
        let key = source.url()
        mediaSources[key] = source
        return key
    }

    /// Detects `mautrix-whatsapp` MP4 GIFs (`info.fi.mau.gif: true` or `xyz.amorgan.gif: true`).
    private static func isGIFVideo(rawJSON: String?, filename: String) -> Bool {
        if let rawJSON {
            if rawJSON.contains("\"fi.mau.gif\":true")
                || rawJSON.contains("\"fi.mau.gif\": true")
                || rawJSON.contains("\"xyz.amorgan.gif\":true")
                || rawJSON.contains("\"xyz.amorgan.gif\": true")
            {
                return true
            }
        }
        return filename.lowercased().hasSuffix(".gif")
    }

    private static func mapReply(_ details: InReplyToDetails?) -> ReplyPreview? {
        guard let details else { return nil }
        switch details.event() {
        case .ready(let content, let sender, let profile, _, _):
            let (name, _) = extractProfile(profile, fallback: sender)
            let body: String
            if case .msgLike(let msgLike) = content, case .message(let msg) = msgLike.kind {
                body = msg.body
            } else {
                body = "Nachricht"
            }
            return ReplyPreview(eventID: details.eventId(), senderName: name, body: body)
        case .pending, .unavailable, .error:
            return ReplyPreview(eventID: details.eventId(), senderName: "Antwort", body: "…")
        }
    }

    private static func mapShieldState(_ shield: ShieldState, isUTD: Bool) -> RawShieldKind {
        if isUTD { return .unableToDecrypt }
        switch shield {
        case .none:
            return .none
        case .red(let code), .grey(let code):
            switch code {
            case .mismatchedSender:
                return .mismatchedSender
            case .unverifiedIdentity, .unsignedDevice, .unknownDevice, .verificationViolation:
                return .unverifiedIdentity
            case .sentInClear:
                return .sentInClear
            case .authenticityNotGuaranteed:
                return .authenticityNotGuaranteed
            }
        }
    }

    private static func extractProfile(_ profile: ProfileDetails, fallback: String) -> (String, String?) {
        switch profile {
        case .ready(let displayName, _, let avatarUrl, _, _):
            return (displayName?.isEmpty == false ? displayName! : fallback, avatarUrl)
        case .pending, .unavailable, .error:
            return (fallback, nil)
        }
    }

    private static func extractLatestPreview(from latest: LatestEventValue) -> (String?, String?, Date?) {
        switch latest {
        case .none:
            return (nil, nil, nil)
        case .remoteInvite(let inviter, let profile):
            let (name, _) = extractProfile(profile, fallback: inviter ?? "Jemand")
            return ("Einladung von \(name)", nil, nil)
        case .remote(let ts, let sender, _, let profile, let content):
            let (name, _) = extractProfile(profile, fallback: sender)
            let date = Date(timeIntervalSince1970: TimeInterval(ts) / 1000.0)
            return (previewText(from: content), name, date)
        case .local(let ts, let sender, let profile, let content, _):
            let (name, _) = extractProfile(profile, fallback: sender)
            let date = Date(timeIntervalSince1970: TimeInterval(ts) / 1000.0)
            return (previewText(from: content), name, date)
        }
    }

    private static func previewText(from content: TimelineItemContent) -> String {
        switch content {
        case .msgLike(let msgLike):
            switch msgLike.kind {
            case .message(let msg):
                switch msg.msgType {
                case .image: return "📷 Bild"
                case .video: return "🎬 Video"
                case .audio(let a): return a.voice != nil ? "🎤 Sprachnachricht" : "🎵 Audio"
                case .file(let f): return "📎 \(f.filename)"
                default: return msg.body
                }
            case .sticker: return "✨ Sticker"
            case .poll(let q, _, _, _, _, _, _): return "📊 \(q)"
            case .redacted: return "Nachricht gelöscht"
            case .unableToDecrypt: return "Verschlüsselte Nachricht"
            case .liveLocation: return "📍 Standort"
            case .other: return "Nachricht"
            }
        case .roomMembership: return "Mitgliedschaft geändert"
        case .profileChange: return "Profil geändert"
        case .callInvite, .rtcNotification: return "Anruf"
        case .state: return "Raum aktualisiert"
        case .failedToParseMessageLike, .failedToParseState: return "Nachricht"
        }
    }

    private static func encodeSlidingSyncVersion(_ version: SlidingSyncVersion) -> String {
        switch version {
        case .none: return "none"
        case .unstable: return "unstable"
        case .stable: return "stable"
        }
    }

    private static func defaultDeviceDisplayName() -> String {
        #if os(macOS)
        return "Eywa! für macOS"
        #else
        return "Eywa! für iOS"
        #endif
    }
}

private extension SlidingSyncVersion {
    static func nativeOrDefault() -> SlidingSyncVersion {
        .stable
    }
}
