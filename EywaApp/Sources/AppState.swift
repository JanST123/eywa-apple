import Foundation
import MatrixRustSDK
import Observation
import SwiftUI
import UserNotifications

#if os(macOS)
import AppKit
#endif

@Observable
final class AppState {
    // Auth & Session
    var homeserverURL: String = EywaGuardPolicy.defaultHomeserverURL
    var isRestoringSession: Bool = true
    var isSignedIn: Bool = false
    var isSigningIn: Bool = false
    var loginError: String?
    var pendingLoginLink: EywaLoginLink?

    var currentUserID: String = ""
    var currentDeviceID: String = ""

    // Settings
    var strictSecurityMode: Bool = false {
        didSet {
            matrixService.strictSecurityMode = strictSecurityMode
            matrixService.refreshTimelineShields()
        }
    }
    var showBridgeRoomAsChat: Bool = UserDefaults.standard.bool(forKey: "eywa.showBridgeRoomAsChat") {
        didSet {
            UserDefaults.standard.set(showBridgeRoomAsChat, forKey: "eywa.showBridgeRoomAsChat")
            if !showBridgeRoomAsChat {
                if let selected = selectedRoom, selected.isWhatsAppBridgeRoom {
                    selectedRoomID = nil
                }
                autoMutedBridgeRoomIDs.removeAll()
                autoMuteBridgeRoomsIfNeeded()
            }
            updateAppBadgeCount()
        }
    }

    // Bridge log
    var bridgeLogEntries: [BridgeLogEntry] = []
    var isLoadingBridgeLog: Bool = false

    // Room list
    var rooms: [RoomSummaryItem] = []
    var invites: [RoomSummaryItem] = []
    var selectedRoomID: String? {
        didSet {
            guard selectedRoomID != oldValue else { return }
            handleRoomSelectionChanged()
        }
    }
    var searchText: String = ""
    var syncStatusText: String?

    // Active timeline
    var timelineEntries: [TimelineEntry] = []
    var typingUsers: [String] = []
    var canPaginateBackwards: Bool = true
    var isPaginating: Bool = false

    // Active thread
    var activeThreadRootEvent: TimelineEventItem?
    var threadEntries: [TimelineEntry] = []

    // Active room details
    var activeRoomTopic: String?
    var activeRoomMembers: [RoomMemberItem] = []
    var activeRoomCanKickMembers: Bool = false
    var activeRoomMuteOption: RoomMuteOption = .unmuted
    var activeRoomMuteUntil: Date?
    var isLoadingRoomMembers: Bool = false

    // Contacts
    let contactsService = ContactsService()

    // Caches
    var avatarCache: [String: Data] = [:]
    var mediaDataCache: [String: Data] = [:]
    var mediaFileURLCache: [String: URL] = [:]
    var loadingMediaKeys: Set<String> = []

    // Feedback
    var activeErrorMessage: String?

    private let matrixService = MatrixService()
    private var loadingAvatarURLs: Set<String> = []
    private var roomOpenTask: Task<Void, Never>?
    private var muteExpiryTasks: [String: Task<Void, Never>] = [:]
    private var autoMutedBridgeRoomIDs: Set<String> = []
    private static let muteUntilDefaultsKey = "eywa.roomMuteUntil"

    var selectedRoom: RoomSummaryItem? {
        guard let selectedRoomID else { return nil }
        return rooms.first(where: { $0.id == selectedRoomID })
    }

    var visibleRooms: [RoomSummaryItem] {
        showBridgeRoomAsChat ? rooms : rooms.filter { !$0.isWhatsAppBridgeRoom }
    }

    var visibleInvites: [RoomSummaryItem] {
        showBridgeRoomAsChat ? invites : invites.filter { !$0.isWhatsAppBridgeRoom }
    }

    var whatsAppBridgeRoom: RoomSummaryItem? {
        rooms.first(where: \.isWhatsAppBridgeRoom)
    }

    init() {
        wireCallbacks()
        Task {
            await restoreSessionOnLaunch()
        }
    }

    private func wireCallbacks() {
        matrixService.onSyncStateChanged = { [weak self] state in
            guard let self else { return }
            switch state {
            case .idle, .running:
                self.syncStatusText = nil
            case .offline:
                self.syncStatusText = "Offline"
            case .error:
                self.syncStatusText = "Verbinde…"
            case .terminated:
                self.syncStatusText = "Pausiert"
            }
        }

        matrixService.onRoomsUpdated = { [weak self] joined, invites in
            guard let self else { return }
            self.rooms = joined
            self.invites = invites
            self.autoMuteBridgeRoomsIfNeeded()
            self.updateAppBadgeCount()
        }

        matrixService.onTimelineUpdated = { [weak self] roomID, entries in
            guard let self, self.selectedRoomID == roomID else { return }
            self.timelineEntries = entries
        }

        matrixService.onThreadTimelineUpdated = { [weak self] rootEventID, entries in
            guard let self, self.activeThreadRootEvent?.eventID == rootEventID else { return }
            self.threadEntries = entries
        }

        matrixService.onTypingUsersUpdated = { [weak self] roomID, names in
            guard let self, self.selectedRoomID == roomID else { return }
            self.typingUsers = names
        }

        let push = PushNotificationManager.shared
        push.onPushTokenReceived = { [weak self] token in
            guard let self, self.isSignedIn else { return }
            self.registerPushTokenWithHomeserver(token)
        }
        push.onOpenRoomRequested = { [weak self] roomID in
            self?.selectedRoomID = roomID
        }
    }

    func registerPushNotifications() {
        PushNotificationManager.shared.requestAuthorizationAndRegister()
        if let existingToken = PushNotificationManager.shared.pushTokenBase64, isSignedIn {
            registerPushTokenWithHomeserver(existingToken)
        }
    }

    private func registerPushTokenWithHomeserver(_ token: String) {
        Task {
            do {
                try await matrixService.registerPushToken(token)
                PushNotificationManager.shared.isPusherRegisteredOnServer = true
                PushNotificationManager.shared.lastRegistrationError = nil
            } catch {
                PushNotificationManager.shared.isPusherRegisteredOnServer = false
                PushNotificationManager.shared.lastRegistrationError = error.localizedDescription
            }
        }
    }

    // MARK: - Session

    func restoreSessionOnLaunch() async {
        isRestoringSession = true
        defer { isRestoringSession = false }

        do {
            let restored = try await matrixService.restoreSavedSessionIfAvailable()
            if restored {
                currentUserID = matrixService.currentUserID
                currentDeviceID = matrixService.currentDeviceID
                homeserverURL = matrixService.currentHomeserverURL
                isSignedIn = true
                registerPushNotifications()
                reconcileTemporaryMutes()
            }
        } catch {
            loginError = "Gespeicherte Sitzung konnte nicht wiederhergestellt werden: \(error.localizedDescription)"
            isSignedIn = false
        }
    }

    func signIn(homeserver: String, username: String, password: String) {
        isSigningIn = true
        loginError = nil

        Task {
            defer { isSigningIn = false }
            do {
                try await matrixService.signIn(
                    homeserver: homeserver,
                    username: username,
                    password: password
                )
                currentUserID = matrixService.currentUserID
                currentDeviceID = matrixService.currentDeviceID
                homeserverURL = matrixService.currentHomeserverURL
                pendingLoginLink = nil
                isSignedIn = true
                registerPushNotifications()
                reconcileTemporaryMutes()
            } catch {
                loginError = "Anmeldung fehlgeschlagen: \(error.localizedDescription)"
            }
        }
    }

    func handleIncomingURL(_ url: URL) {
        guard let link = EywaLoginLink.parse(url) else { return }
        applyLoginLink(link)
    }

    func applyLoginLink(_ link: EywaLoginLink) {
        guard !isSignedIn else { return }
        pendingLoginLink = link
        if let password = link.password, !password.isEmpty {
            signIn(homeserver: link.homeserver, username: link.username, password: password)
        }
    }

    func signOut() {
        muteExpiryTasks.values.forEach { $0.cancel() }
        muteExpiryTasks.removeAll()
        autoMutedBridgeRoomIDs.removeAll()
        Task {
            await matrixService.signOut()
            isSignedIn = false
            selectedRoomID = nil
            rooms = []
            invites = []
            timelineEntries = []
            typingUsers = []
            avatarCache = [:]
            mediaDataCache = [:]
            mediaFileURLCache = [:]
            loadingMediaKeys = []
            currentUserID = ""
            currentDeviceID = ""
            activeRoomMuteOption = .unmuted
            activeRoomMuteUntil = nil
            bridgeLogEntries = []
            updateAppBadgeCount()
        }
    }

    func loadBridgeLog() {
        guard let bridgeRoom = whatsAppBridgeRoom else {
            bridgeLogEntries = []
            return
        }
        isLoadingBridgeLog = true
        Task {
            defer { isLoadingBridgeLog = false }
            do {
                bridgeLogEntries = try await matrixService.fetchBridgeLogEntries(roomID: bridgeRoom.id)
            } catch {
                activeErrorMessage = "Bridge-Log konnte nicht geladen werden: \(error.localizedDescription)"
            }
        }
    }

    private func autoMuteBridgeRoomsIfNeeded() {
        guard !showBridgeRoomAsChat else { return }
        for room in rooms where room.isWhatsAppBridgeRoom && !room.isMuted {
            guard autoMutedBridgeRoomIDs.insert(room.id).inserted else { continue }
            let roomID = room.id
            Task {
                do {
                    try await matrixService.setRoomMuted(roomID: roomID, muted: true)
                    updateCachedRoomMuteFlag(roomID: roomID, isMuted: true)
                } catch {
                    autoMutedBridgeRoomIDs.remove(roomID)
                }
            }
        }
    }

    private func updateAppBadgeCount() {
        let unreadCount = visibleRooms
            .filter { !$0.isMuted }
            .reduce(0) { $0 + Int($1.badgeCount) } + visibleInvites.count
        UNUserNotificationCenter.current().setBadgeCount(unreadCount) { _ in }
        #if os(macOS)
        NSApplication.shared.dockTile.badgeLabel = unreadCount > 0 ? "\(unreadCount)" : nil
        #endif
    }

    // MARK: - Invites

    func acceptInvite(roomID: String) {
        Task {
            do {
                try await matrixService.acceptInvite(roomID: roomID)
                selectedRoomID = roomID
            } catch {
                activeErrorMessage = "Einladung konnte nicht angenommen werden: \(error.localizedDescription)"
            }
        }
    }

    func declineInvite(roomID: String) {
        Task {
            do {
                try await matrixService.declineInvite(roomID: roomID)
            } catch {
                activeErrorMessage = "Einladung konnte nicht abgelehnt werden: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Timeline

    private func handleRoomSelectionChanged() {
        roomOpenTask?.cancel()
        timelineEntries = []
        typingUsers = []
        canPaginateBackwards = true
        isPaginating = false

        guard let roomID = selectedRoomID else {
            matrixService.detachActiveTimeline()
            return
        }

        roomOpenTask = Task {
            do {
                try await matrixService.openRoom(roomID: roomID)
                loadActiveRoomDetails()
            } catch {
                if !Task.isCancelled {
                    activeErrorMessage = "Chat konnte nicht geöffnet werden: \(error.localizedDescription)"
                }
            }
        }
    }

    func paginateBackwards() {
        guard !isPaginating, canPaginateBackwards else { return }
        isPaginating = true
        Task {
            defer { isPaginating = false }
            do {
                let hitStart = try await matrixService.paginateBackwards(numEvents: 30)
                if hitStart {
                    canPaginateBackwards = false
                }
            } catch {
                activeErrorMessage = "Ältere Nachrichten konnten nicht geladen werden: \(error.localizedDescription)"
            }
        }
    }

    func sendText(_ text: String, replyToEventID: String?) {
        Task {
            do {
                try await matrixService.sendText(text, replyToEventID: replyToEventID)
            } catch {
                activeErrorMessage = "Nachricht konnte nicht gesendet werden: \(error.localizedDescription)"
            }
        }
    }

    func editText(eventID: String, newText: String) {
        Task {
            do {
                try await matrixService.editText(eventID: eventID, newText: newText)
            } catch {
                activeErrorMessage = "Nachricht konnte nicht bearbeitet werden: \(error.localizedDescription)"
            }
        }
    }

    func redact(eventID: String) {
        Task {
            do {
                try await matrixService.redact(eventID: eventID)
            } catch {
                activeErrorMessage = "Nachricht konnte nicht gelöscht werden: \(error.localizedDescription)"
            }
        }
    }

    func toggleReaction(eventID: String, key: String) {
        Task {
            do {
                try await matrixService.toggleReaction(eventID: eventID, key: key)
            } catch {
                activeErrorMessage = "Reaktion fehlgeschlagen: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Threads & Polls

    func openThread(rootEvent: TimelineEventItem) {
        guard let rootEventID = rootEvent.eventID else { return }
        activeThreadRootEvent = rootEvent
        threadEntries = []
        Task {
            do {
                try await matrixService.openThread(rootEventID: rootEventID)
            } catch {
                activeErrorMessage = "Thread konnte nicht geöffnet werden: \(error.localizedDescription)"
            }
        }
    }

    func closeThread() {
        matrixService.detachActiveThread()
        activeThreadRootEvent = nil
        threadEntries = []
    }

    func sendThreadReply(_ text: String) {
        Task {
            do {
                try await matrixService.sendThreadText(text)
            } catch {
                activeErrorMessage = "Thread-Antwort fehlgeschlagen: \(error.localizedDescription)"
            }
        }
    }

    func createPoll(question: String, answers: [String], isDisclosed: Bool) {
        Task {
            do {
                try await matrixService.createPoll(question: question, answers: answers, isDisclosed: isDisclosed)
            } catch {
                activeErrorMessage = "Umfrage konnte nicht erstellt werden: \(error.localizedDescription)"
            }
        }
    }

    func votePoll(pollEventID: String, answerID: String) {
        Task {
            do {
                try await matrixService.votePoll(pollEventID: pollEventID, answerID: answerID)
            } catch {
                activeErrorMessage = "Abstimmung fehlgeschlagen: \(error.localizedDescription)"
            }
        }
    }

    func endPoll(pollEventID: String, fallbackText: String) {
        Task {
            do {
                try await matrixService.endPoll(pollEventID: pollEventID, fallbackText: fallbackText)
            } catch {
                activeErrorMessage = "Umfrage konnte nicht beendet werden: \(error.localizedDescription)"
            }
        }
    }

    func sendFile(at url: URL) {
        Task {
            do {
                try await matrixService.sendFile(at: url)
            } catch {
                activeErrorMessage = "Datei konnte nicht gesendet werden: \(error.localizedDescription)"
            }
        }
    }

    func sendVoiceMessage(fileURL: URL, duration: TimeInterval, waveform: [Float]) {
        Task {
            do {
                try await matrixService.sendVoiceMessage(fileURL: fileURL, duration: duration, waveform: waveform)
            } catch {
                activeErrorMessage = "Sprachnachricht konnte nicht gesendet werden: \(error.localizedDescription)"
            }
        }
    }

    func sendGIF(_ item: GIFSearchResult) {
        Task {
            do {
                try await matrixService.sendGIF(item)
            } catch {
                activeErrorMessage = "GIF konnte nicht gesendet werden: \(error.localizedDescription)"
            }
        }
    }

    func sendSticker(_ sticker: EywaStickerItem) {
        guard let pngData = sticker.renderPNGData() else { return }
        Task {
            do {
                try await matrixService.sendSticker(data: pngData, label: sticker.label)
            } catch {
                activeErrorMessage = "Sticker konnte nicht gesendet werden: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Room Management

    func startDirectChat(with recipient: ChatRecipient) {
        Task {
            do {
                if let roomID = try await matrixService.startDirectChat(with: recipient) {
                    selectedRoomID = roomID
                }
            } catch {
                activeErrorMessage = "Chat konnte nicht gestartet werden: \(error.localizedDescription)"
            }
        }
    }

    func createGroup(name: String, recipients: [ChatRecipient]) {
        Task {
            do {
                let newRoomID = try await matrixService.createGroup(name: name, recipients: recipients)
                selectedRoomID = newRoomID
            } catch {
                activeErrorMessage = "Gruppe konnte nicht erstellt werden: \(error.localizedDescription)"
            }
        }
    }

    func loadActiveRoomDetails() {
        isLoadingRoomMembers = true
        let roomID = selectedRoomID
        Task {
            defer { isLoadingRoomMembers = false }
            do {
                let details = try await matrixService.fetchActiveRoomDetails()
                activeRoomTopic = details.topic
                activeRoomMembers = details.members
                activeRoomCanKickMembers = details.canKickMembers
                if let roomID {
                    await refreshMuteState(for: roomID)
                }
            } catch {
                activeErrorMessage = "Chat-Details konnten nicht geladen werden: \(error.localizedDescription)"
            }
        }
    }

    func setActiveRoomMuteOption(_ option: RoomMuteOption) {
        guard let roomID = selectedRoomID else { return }
        let previousOption = activeRoomMuteOption
        let previousUntil = activeRoomMuteUntil

        activeRoomMuteOption = option
        let newExpiry: Date? = option == .for8Hours ? Date().addingTimeInterval(8 * 3600) : nil
        activeRoomMuteUntil = newExpiry
        updateStoredMuteUntil(for: roomID, date: newExpiry)
        scheduleMuteExpiryIfNeeded(for: roomID, until: newExpiry)
        updateCachedRoomMuteFlag(roomID: roomID, isMuted: option != .unmuted)

        Task {
            do {
                try await matrixService.setRoomMuted(roomID: roomID, muted: option != .unmuted)
            } catch {
                activeRoomMuteOption = previousOption
                activeRoomMuteUntil = previousUntil
                updateStoredMuteUntil(for: roomID, date: previousUntil)
                scheduleMuteExpiryIfNeeded(for: roomID, until: previousUntil)
                updateCachedRoomMuteFlag(roomID: roomID, isMuted: previousOption != .unmuted)
                activeErrorMessage = "Stummschaltung konnte nicht geändert werden: \(error.localizedDescription)"
            }
        }
    }

    private func refreshMuteState(for roomID: String) async {
        let mode = try? await matrixService.getRoomNotificationMode(roomID: roomID)
        let storedExpiry = storedMuteUntilMap()[roomID]

        if mode == .mute {
            if let storedExpiry, storedExpiry > Date() {
                activeRoomMuteOption = .for8Hours
                activeRoomMuteUntil = storedExpiry
                scheduleMuteExpiryIfNeeded(for: roomID, until: storedExpiry)
            } else {
                if storedExpiry != nil {
                    updateStoredMuteUntil(for: roomID, date: nil)
                }
                activeRoomMuteOption = .always
                activeRoomMuteUntil = nil
            }
        } else {
            if storedExpiry != nil {
                updateStoredMuteUntil(for: roomID, date: nil)
                muteExpiryTasks[roomID]?.cancel()
                muteExpiryTasks[roomID] = nil
            }
            activeRoomMuteOption = .unmuted
            activeRoomMuteUntil = nil
        }
    }

    private func reconcileTemporaryMutes() {
        let now = Date()
        let map = storedMuteUntilMap()
        for (roomID, expiry) in map {
            if expiry <= now {
                updateStoredMuteUntil(for: roomID, date: nil)
                Task {
                    try? await matrixService.setRoomMuted(roomID: roomID, muted: false)
                    updateCachedRoomMuteFlag(roomID: roomID, isMuted: false)
                    if selectedRoomID == roomID {
                        activeRoomMuteOption = .unmuted
                        activeRoomMuteUntil = nil
                    }
                }
            } else {
                scheduleMuteExpiryIfNeeded(for: roomID, until: expiry)
            }
        }
    }

    private func scheduleMuteExpiryIfNeeded(for roomID: String, until expiry: Date?) {
        muteExpiryTasks[roomID]?.cancel()
        muteExpiryTasks[roomID] = nil
        guard let expiry else { return }

        let delay = max(0, expiry.timeIntervalSinceNow)
        muteExpiryTasks[roomID] = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return
            }
            guard let self else { return }
            self.updateStoredMuteUntil(for: roomID, date: nil)
            self.muteExpiryTasks[roomID] = nil
            try? await self.matrixService.setRoomMuted(roomID: roomID, muted: false)
            self.updateCachedRoomMuteFlag(roomID: roomID, isMuted: false)
            if self.selectedRoomID == roomID {
                self.activeRoomMuteOption = .unmuted
                self.activeRoomMuteUntil = nil
            }
        }
    }

    private func storedMuteUntilMap() -> [String: Date] {
        guard let raw = UserDefaults.standard.dictionary(forKey: Self.muteUntilDefaultsKey) as? [String: Double] else {
            return [:]
        }
        return raw.mapValues { Date(timeIntervalSince1970: $0) }
    }

    private func updateStoredMuteUntil(for roomID: String, date: Date?) {
        var raw = (UserDefaults.standard.dictionary(forKey: Self.muteUntilDefaultsKey) as? [String: Double]) ?? [:]
        if let date {
            raw[roomID] = date.timeIntervalSince1970
        } else {
            raw.removeValue(forKey: roomID)
        }
        UserDefaults.standard.set(raw, forKey: Self.muteUntilDefaultsKey)
    }

    private func updateCachedRoomMuteFlag(roomID: String, isMuted: Bool) {
        guard let index = rooms.firstIndex(where: { $0.id == roomID }) else { return }
        let existing = rooms[index]
        guard existing.isMuted != isMuted else { return }
        rooms[index] = RoomSummaryItem(
            id: existing.id,
            name: existing.name,
            avatarURL: existing.avatarURL,
            lastMessagePreview: existing.lastMessagePreview,
            lastMessageSender: existing.lastMessageSender,
            lastMessageTimestamp: existing.lastMessageTimestamp,
            unreadNotifications: existing.unreadNotifications,
            unreadHighlights: existing.unreadHighlights,
            unreadMessages: existing.unreadMessages,
            isDirect: existing.isDirect,
            isEncrypted: existing.isEncrypted,
            isMuted: isMuted,
            isWhatsAppBridgeRoom: existing.isWhatsAppBridgeRoom,
            membership: existing.membership,
            inviterName: existing.inviterName
        )
        updateAppBadgeCount()
    }

    func updateActiveRoomName(_ name: String) {
        Task {
            do {
                try await matrixService.updateActiveRoomName(name)
            } catch {
                activeErrorMessage = "Chatname konnte nicht geändert werden: \(error.localizedDescription)"
            }
        }
    }

    func updateActiveRoomTopic(_ topic: String) {
        Task {
            do {
                try await matrixService.updateActiveRoomTopic(topic)
                activeRoomTopic = topic
            } catch {
                activeErrorMessage = "Thema konnte nicht geändert werden: \(error.localizedDescription)"
            }
        }
    }

    func uploadActiveRoomAvatar(at url: URL) {
        Task {
            do {
                try await matrixService.uploadActiveRoomAvatar(at: url)
            } catch {
                activeErrorMessage = "Profilbild konnte nicht hochgeladen werden: \(error.localizedDescription)"
            }
        }
    }

    func inviteRecipientToActiveRoom(_ recipient: ChatRecipient) {
        Task {
            do {
                try await matrixService.inviteRecipientToActiveRoom(recipient)
                loadActiveRoomDetails()
            } catch {
                activeErrorMessage = "Einladung fehlgeschlagen: \(error.localizedDescription)"
            }
        }
    }

    func kickMemberFromActiveRoom(_ member: RoomMemberItem) {
        Task {
            do {
                try await matrixService.kickUserFromActiveRoom(member.userID)
                loadActiveRoomDetails()
            } catch {
                activeErrorMessage = "\(member.displayName) konnte nicht entfernt werden: \(error.localizedDescription)"
            }
        }
    }

    func leaveActiveRoom() {
        Task {
            do {
                try await matrixService.leaveActiveRoom()
                selectedRoomID = nil
            } catch {
                activeErrorMessage = "Chat konnte nicht verlassen werden: \(error.localizedDescription)"
            }
        }
    }

    func setTyping(_ isTyping: Bool) {
        Task {
            await matrixService.setTyping(isTyping)
        }
    }

    func markActiveRoomAsRead() {
        Task {
            await matrixService.markActiveRoomAsRead()
        }
    }

    // MARK: - Media & Avatars

    func loadAvatar(mxcURL: String) {
        guard avatarCache[mxcURL] == nil, !loadingAvatarURLs.contains(mxcURL) else { return }
        loadingAvatarURLs.insert(mxcURL)
        Task {
            defer { loadingAvatarURLs.remove(mxcURL) }
            if let data = try? await matrixService.loadAvatarData(mxcURL: mxcURL) {
                avatarCache[mxcURL] = data
            }
        }
    }

    func loadMedia(for descriptor: MediaDescriptor) {
        let key = descriptor.cacheKey
        guard mediaFileURLCache[key] == nil, !loadingMediaKeys.contains(key) else { return }
        loadingMediaKeys.insert(key)
        Task {
            defer { loadingMediaKeys.remove(key) }
            do {
                let (data, fileURL) = try await matrixService.loadMedia(descriptor: descriptor)
                mediaFileURLCache[key] = fileURL
                if let data {
                    mediaDataCache[key] = data
                }
            } catch {
                // Media may have expired (7d Synapse retention); keep placeholder quietly
            }
        }
    }
}
