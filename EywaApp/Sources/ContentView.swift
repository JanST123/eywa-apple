import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @State private var showSettings = false

    var body: some View {
        @Bindable var bindableState = appState

        Group {
            if appState.isRestoringSession {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                    Text("Eywa! wird gestartet…")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !appState.isSignedIn {
                LoginView(
                    defaultHomeserver: EywaGuardPolicy.defaultServerDisplay,
                    isBusy: appState.isSigningIn,
                    errorMessage: appState.loginError
                ) { homeserver, username, password in
                    appState.signIn(homeserver: homeserver, username: username, password: password)
                }
            } else {
                NavigationSplitView {
                    RoomListView(
                        rooms: appState.rooms,
                        invites: appState.invites,
                        avatars: appState.avatarCache,
                        syncStatusText: appState.syncStatusText,
                        selectedRoomID: $bindableState.selectedRoomID,
                        searchText: $bindableState.searchText,
                        onAcceptInvite: { appState.acceptInvite(roomID: $0) },
                        onDeclineInvite: { appState.declineInvite(roomID: $0) },
                        onOpenSettings: { showSettings = true },
                        onLoadAvatar: { appState.loadAvatar(mxcURL: $0) }
                    )
                    #if os(macOS)
                    .navigationSplitViewColumnWidth(min: 250, ideal: 290, max: 380)
                    #endif
                } detail: {
                    if let room = appState.selectedRoom {
                        ChatDetailView(
                            room: room,
                            roomAvatarData: room.avatarURL.flatMap { appState.avatarCache[$0] },
                            entries: appState.timelineEntries,
                            typingUsers: appState.typingUsers,
                            canPaginateBackwards: appState.canPaginateBackwards,
                            isPaginating: appState.isPaginating,
                            mediaDataCache: appState.mediaDataCache,
                            mediaFileURLCache: appState.mediaFileURLCache,
                            loadingMediaKeys: appState.loadingMediaKeys,
                            senderAvatars: appState.avatarCache,
                            onSendText: { text, replyTo in
                                appState.sendText(text, replyToEventID: replyTo)
                            },
                            onEditText: { eventID, newText in
                                appState.editText(eventID: eventID, newText: newText)
                            },
                            onRedact: { eventID in
                                appState.redact(eventID: eventID)
                            },
                            onToggleReaction: { eventID, key in
                                appState.toggleReaction(eventID: eventID, key: key)
                            },
                            onSendFile: { url in
                                appState.sendFile(at: url)
                            },
                            onPaginateBackwards: {
                                appState.paginateBackwards()
                            },
                            onTypingChanged: { isTyping in
                                appState.setTyping(isTyping)
                            },
                            onMarkRead: {
                                appState.markActiveRoomAsRead()
                            },
                            onRequestMedia: { descriptor in
                                appState.loadMedia(for: descriptor)
                            },
                            onLoadAvatar: { mxcURL in
                                appState.loadAvatar(mxcURL: mxcURL)
                            }
                        )
                    } else {
                        ContentUnavailableView(
                            "Wähle einen Chat",
                            systemImage: "bubble.left.and.bubble.right",
                            description: Text("Tippe links auf einen Chat, um Nachrichten zu lesen oder zu schreiben.")
                        )
                    }
                }
                .sheet(isPresented: $showSettings) {
                    SettingsView(
                        userID: appState.currentUserID,
                        deviceID: appState.currentDeviceID,
                        homeserverURL: appState.homeserverURL,
                        strictSecurityMode: $bindableState.strictSecurityMode,
                        onSignOut: { appState.signOut() }
                    )
                }
                .alert(
                    "Hinweis",
                    isPresented: Binding(
                        get: { appState.activeErrorMessage != nil },
                        set: { if !$0 { appState.activeErrorMessage = nil } }
                    )
                ) {
                    Button("OK", role: .cancel) {
                        appState.activeErrorMessage = nil
                    }
                } message: {
                    Text(appState.activeErrorMessage ?? "")
                }
            }
        }
    }
}

#Preview {
    ContentView()
        .environment(AppState())
}
