import Foundation
import MatrixRustSDK
import Observation
import SwiftUI

@Observable
final class AppState {
    // Auth & Session
    var homeserverURL: String = EywaGuardPolicy.defaultHomeserverURL
    var isRestoringSession: Bool = true
    var isSignedIn: Bool = false
    var isSigningIn: Bool = false
    var loginError: String?

    var currentUserID: String = ""
    var currentDeviceID: String = ""

    // Settings
    var strictSecurityMode: Bool = false {
        didSet {
            matrixService.strictSecurityMode = strictSecurityMode
            matrixService.refreshTimelineShields()
        }
    }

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

    var selectedRoom: RoomSummaryItem? {
        guard let selectedRoomID else { return nil }
        return rooms.first(where: { $0.id == selectedRoomID })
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
        }

        matrixService.onTimelineUpdated = { [weak self] roomID, entries in
            guard let self, self.selectedRoomID == roomID else { return }
            self.timelineEntries = entries
        }

        matrixService.onTypingUsersUpdated = { [weak self] roomID, names in
            guard let self, self.selectedRoomID == roomID else { return }
            self.typingUsers = names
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
                isSignedIn = true
            } catch {
                loginError = "Anmeldung fehlgeschlagen: \(error.localizedDescription)"
            }
        }
    }

    func signOut() {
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
        }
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

    func sendFile(at url: URL) {
        Task {
            do {
                try await matrixService.sendFile(at: url)
            } catch {
                activeErrorMessage = "Datei konnte nicht gesendet werden: \(error.localizedDescription)"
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
