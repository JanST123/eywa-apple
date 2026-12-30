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

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Nicht angemeldet."
        case .roomNotFound: return "Der ausgewählte Chat wurde nicht gefunden."
        case .timelineNotReady: return "Der Chatverlauf wird noch geladen."
        case .invalidMediaURL: return "Ungültige Medien-URL."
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

    private var rawRooms: [Room] = []
    private var roomMap: [String: Room] = [:]

    // Active room timeline state
    private var activeRoomID: String?
    private var activeRoom: Room?
    private var activeTimeline: Timeline?
    private var activeTimelineHandle: TaskHandle?
    private var activeTypingHandle: TaskHandle?
    private var rawTimelineItems: [TimelineItem] = []

    // Media source lookup & local file handles (kept alive while cached)
    private var mediaSources: [String: MediaSource] = [:]
    private var mediaFileHandles: [String: MediaFileHandle] = [:]

    var strictSecurityMode: Bool = false

    var onSyncStateChanged: ((SyncServiceState) -> Void)?
    var onRoomsUpdated: ((_ joined: [RoomSummaryItem], _ invites: [RoomSummaryItem]) -> Void)?
    var onTimelineUpdated: ((_ roomID: String, _ entries: [TimelineEntry]) -> Void)?
    var onTypingUsersUpdated: ((_ roomID: String, _ userNames: [String]) -> Void)?

    private(set) var currentUserID: String = ""
    private(set) var currentDeviceID: String = ""
    private(set) var currentHomeserverURL: String = EywaGuardPolicy.defaultHomeserverURL

    // MARK: - Storage Paths

    private var baseDataDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("EywaMatrix/data", isDirectory: true)
    }

    private var baseCacheDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        return caches.appendingPathComponent("EywaMatrix/cache", isDirectory: true)
    }

    private var mediaTempDirectory: URL {
        let dir = baseCacheDirectory.appendingPathComponent("media-files", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func ensureStoreDirectories() throws {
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
            .slidingSyncVersionBuilder(versionBuilder: .discover)
            .roomKeyRecipientStrategy(strategy: .allDevices)
            .decryptionSettings(
                decryptionSettings: DecryptionSettings(senderDeviceTrustRequirement: .untrusted)
            )
            .backupDownloadStrategy(backupDownloadStrategy: .afterDecryptionFailure)
            .autoEnableCrossSigning(autoEnableCrossSigning: true)
            .autoEnableBackups(autoEnableBackups: true)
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

    private func stopEverything() async {
        detachActiveTimeline()
        roomListEntriesHandle?.cancel()
        roomListEntriesHandle = nil
        roomListController = nil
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

        let result = allRooms.entriesWithDynamicAdapters(
            pageSize: 50,
            listener: RoomListEntriesBridge { [weak self] updates in
                Task { @MainActor [weak self] in
                    await self?.applyRoomListUpdates(updates)
                }
            }
        )
        self.roomListController = result.controller()
        self.roomListEntriesHandle = result.entriesStream()
        _ = result.controller().setFilter(kind: .all(filters: []))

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
        activeTimelineHandle?.cancel()
        activeTimelineHandle = nil
        activeTypingHandle?.cancel()
        activeTypingHandle = nil
        activeTimeline = nil
        activeRoom = nil
        activeRoomID = nil
        rawTimelineItems = []
    }

    func refreshTimelineShields() {
        guard let roomID = activeRoomID else { return }
        emitMappedTimeline(for: roomID)
    }

    private func applyTimelineDiffs(_ diffs: [TimelineDiff], roomID: String) {
        guard activeRoomID == roomID else { return }

        for diff in diffs {
            switch diff {
            case .append(let values):
                rawTimelineItems.append(contentsOf: values)
            case .clear:
                rawTimelineItems.removeAll()
            case .pushFront(let value):
                rawTimelineItems.insert(value, at: 0)
            case .pushBack(let value):
                rawTimelineItems.append(value)
            case .popFront:
                if !rawTimelineItems.isEmpty { rawTimelineItems.removeFirst() }
            case .popBack:
                if !rawTimelineItems.isEmpty { rawTimelineItems.removeLast() }
            case .insert(let index, let value):
                let idx = min(Int(index), rawTimelineItems.count)
                rawTimelineItems.insert(value, at: idx)
            case .set(let index, let value):
                let idx = Int(index)
                if idx < rawTimelineItems.count {
                    rawTimelineItems[idx] = value
                }
            case .remove(let index):
                let idx = Int(index)
                if idx < rawTimelineItems.count {
                    rawTimelineItems.remove(at: idx)
                }
            case .truncate(let length):
                let len = min(Int(length), rawTimelineItems.count)
                rawTimelineItems = Array(rawTimelineItems.prefix(len))
            case .reset(let values):
                rawTimelineItems = values
            }
        }

        emitMappedTimeline(for: roomID)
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
        let mimeType = utType?.preferredMIMEType ?? "application/octet-stream"

        let params = UploadParameters(
            source: .data(bytes: data, filename: filename),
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
        let (contentKind, isEdited, replyTo) = mapTimelineContent(event.content, rawJSON: rawJSON)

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
            readByNames: readBy
        )
        return TimelineEntry(id: uniqueID, kind: .event(mappedEvent))
    }

    private func mapTimelineContent(
        _ content: TimelineItemContent,
        rawJSON: String?
    ) -> (TimelineContentKind, Bool, ReplyPreview?) {
        switch content {
        case .msgLike(let msgLike):
            let reply = Self.mapReply(msgLike.inReplyTo)
            switch msgLike.kind {
            case .message(let msg):
                let kind = mapMessageType(msg.msgType, body: msg.body, rawJSON: rawJSON)
                return (kind, msg.isEdited, reply)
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
                    cacheKey: key,
                    isGIF: info.isAnimated ?? true,
                    isVoice: false
                )
                return (.sticker(desc), false, reply)
            case .poll(let question, _, _, _, _, _, let hasBeenEdited):
                return (.notice(body: "📊 Umfrage: \(question)", html: nil), hasBeenEdited, reply)
            case .redacted:
                return (.redacted, false, nil)
            case .unableToDecrypt:
                return (.unableToDecrypt, false, reply)
            case .liveLocation:
                return (.notice(body: "📍 Live-Standort geteilt", html: nil), false, reply)
            case .other:
                return (.unsupported("Nicht unterstützte Nachricht"), false, reply)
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
            return (.state(text), false, nil)

        case .profileChange(let displayName, let prevDisplayName, _, _):
            if let displayName, displayName != prevDisplayName {
                return (.state("\(prevDisplayName ?? "Jemand") heißt jetzt \(displayName)"), false, nil)
            }
            return (.state("Profilbild geändert"), false, nil)

        case .callInvite, .rtcNotification:
            return (.state("Anruf-Ereignis"), false, nil)

        case .state:
            return (.state("Raum-Einstellung aktualisiert"), false, nil)

        case .failedToParseMessageLike, .failedToParseState:
            return (.unsupported("Nachricht konnte nicht gelesen werden"), false, nil)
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
                cacheKey: key,
                isGIF: isGIF,
                isVoice: false
            )
            return .video(desc)
        case .audio(let content):
            let key = registerMediaSource(content.source)
            let durationMs = content.info?.duration.map { UInt64($0 * 1000.0) }
            let desc = MediaDescriptor(
                body: content.caption ?? content.filename,
                filename: content.filename,
                mimeType: content.info?.mimetype ?? "audio/ogg",
                width: nil,
                height: nil,
                size: content.info?.size,
                durationMs: durationMs,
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
