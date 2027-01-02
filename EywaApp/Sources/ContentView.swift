import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @State private var showSettings = false
    @State private var showCreateRoom = false
    @State private var showRoomDetails = false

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
                    pendingLoginLink: appState.pendingLoginLink,
                    isBusy: appState.isSigningIn,
                    errorMessage: appState.loginError,
                    onSignIn: { homeserver, username, password in
                        appState.signIn(homeserver: homeserver, username: username, password: password)
                    },
                    onQRLoginLink: { link in
                        appState.applyLoginLink(link)
                    }
                )
            } else {
                NavigationSplitView {
                    RoomListView(
                        rooms: appState.visibleRooms,
                        invites: appState.visibleInvites,
                        avatars: appState.avatarCache,
                        syncStatusText: appState.syncStatusText,
                        selectedRoomID: $bindableState.selectedRoomID,
                        searchText: $bindableState.searchText,
                        onAcceptInvite: { appState.acceptInvite(roomID: $0) },
                        onDeclineInvite: { appState.declineInvite(roomID: $0) },
                        onCreateRoom: { showCreateRoom = true },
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
                            roomMembers: appState.activeRoomMembers,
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
                            onOpenThread: { rootEvent in
                                appState.openThread(rootEvent: rootEvent)
                            },
                            onCreatePoll: { question, answers, isDisclosed in
                                appState.createPoll(question: question, answers: answers, isDisclosed: isDisclosed)
                            },
                            onVotePoll: { pollID, answerID in
                                appState.votePoll(pollEventID: pollID, answerID: answerID)
                            },
                            onEndPoll: { pollID, fallback in
                                appState.endPoll(pollEventID: pollID, fallbackText: fallback)
                            },
                            onSendFile: { url in
                                appState.sendFile(at: url)
                            },
                            onSendVoiceMessage: { url, duration, waveform in
                                appState.sendVoiceMessage(fileURL: url, duration: duration, waveform: waveform)
                            },
                            onSendGIF: { item in
                                appState.sendGIF(item)
                            },
                            onSendSticker: { sticker in
                                appState.sendSticker(sticker)
                            },
                            onOpenSettings: {
                                showSettings = true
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
                            },
                            onOpenRoomDetails: {
                                appState.loadActiveRoomDetails()
                                showRoomDetails = true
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
                        showBridgeRoomAsChat: $bindableState.showBridgeRoomAsChat,
                        hasBridgeRoom: appState.whatsAppBridgeRoom != nil,
                        bridgeLogEntries: appState.bridgeLogEntries,
                        isLoadingBridgeLog: appState.isLoadingBridgeLog,
                        onLoadBridgeLog: { appState.loadBridgeLog() },
                        onSignOut: { appState.signOut() }
                    )
                }
                .sheet(isPresented: $showCreateRoom) {
                    CreateRoomSheet(
                        contactsService: appState.contactsService,
                        onStartDirectChat: { appState.startDirectChat(with: $0) },
                        onCreateGroup: { name, recipients in
                            appState.createGroup(name: name, recipients: recipients)
                        }
                    )
                }
                .sheet(isPresented: $showRoomDetails) {
                    if let room = appState.selectedRoom {
                        RoomDetailsView(
                            room: room,
                            currentUserID: appState.currentUserID,
                            roomAvatarData: room.avatarURL.flatMap { appState.avatarCache[$0] },
                            members: appState.activeRoomMembers,
                            avatars: appState.avatarCache,
                            isLoadingMembers: appState.isLoadingRoomMembers,
                            canKickMembers: appState.activeRoomCanKickMembers,
                            muteOption: appState.activeRoomMuteOption,
                            muteUntil: appState.activeRoomMuteUntil,
                            contactsService: appState.contactsService,
                            onUpdateName: { appState.updateActiveRoomName($0) },
                            onUploadAvatar: { appState.uploadActiveRoomAvatar(at: $0) },
                            onInviteRecipient: { appState.inviteRecipientToActiveRoom($0) },
                            onKickMember: { appState.kickMemberFromActiveRoom($0) },
                            onSelectMuteOption: { appState.setActiveRoomMuteOption($0) },
                            onLeaveRoom: { appState.leaveActiveRoom() },
                            onLoadAvatar: { appState.loadAvatar(mxcURL: $0) }
                        )
                    }
                }
                .sheet(
                    item: Binding(
                        get: { appState.activeThreadRootEvent },
                        set: { if $0 == nil { appState.closeThread() } }
                    )
                ) { rootEvent in
                    ThreadSheetView(
                        rootEvent: rootEvent,
                        entries: appState.threadEntries,
                        mediaDataCache: appState.mediaDataCache,
                        mediaFileURLCache: appState.mediaFileURLCache,
                        loadingMediaKeys: appState.loadingMediaKeys,
                        senderAvatars: appState.avatarCache,
                        onSendReply: { appState.sendThreadReply($0) },
                        onToggleReaction: { appState.toggleReaction(eventID: $0, key: $1) },
                        onVotePoll: { appState.votePoll(pollEventID: $0, answerID: $1) },
                        onEndPoll: { appState.endPoll(pollEventID: $0, fallbackText: $1) },
                        onRequestMedia: { appState.loadMedia(for: $0) },
                        onLoadAvatar: { appState.loadAvatar(mxcURL: $0) },
                        onClose: { appState.closeThread() }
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
