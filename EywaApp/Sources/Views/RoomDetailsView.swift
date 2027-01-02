import SwiftUI
import UniformTypeIdentifiers

struct RoomDetailsView: View {
    let room: RoomSummaryItem
    let currentUserID: String
    let roomAvatarData: Data?
    let members: [RoomMemberItem]
    let avatars: [String: Data]
    let isLoadingMembers: Bool
    let canKickMembers: Bool
    let muteOption: RoomMuteOption
    let muteUntil: Date?
    let contactsService: ContactsService

    let onUpdateName: (String) -> Void
    let onUploadAvatar: (URL) -> Void
    let onInviteRecipient: (ChatRecipient) -> Void
    let onKickMember: (RoomMemberItem) -> Void
    let onSelectMuteOption: (RoomMuteOption) -> Void
    let onLeaveRoom: () -> Void
    let onLoadAvatar: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var editedName: String
    @State private var inviteQuery: String = ""
    @State private var showAvatarPicker: Bool = false
    @State private var confirmLeave: Bool = false
    @State private var memberToKick: RoomMemberItem?

    init(
        room: RoomSummaryItem,
        currentUserID: String,
        roomAvatarData: Data?,
        members: [RoomMemberItem],
        avatars: [String: Data],
        isLoadingMembers: Bool,
        canKickMembers: Bool,
        muteOption: RoomMuteOption,
        muteUntil: Date?,
        contactsService: ContactsService,
        onUpdateName: @escaping (String) -> Void,
        onUploadAvatar: @escaping (URL) -> Void,
        onInviteRecipient: @escaping (ChatRecipient) -> Void,
        onKickMember: @escaping (RoomMemberItem) -> Void,
        onSelectMuteOption: @escaping (RoomMuteOption) -> Void,
        onLeaveRoom: @escaping () -> Void,
        onLoadAvatar: @escaping (String) -> Void
    ) {
        self.room = room
        self.currentUserID = currentUserID
        self.roomAvatarData = roomAvatarData
        self.members = members
        self.avatars = avatars
        self.isLoadingMembers = isLoadingMembers
        self.canKickMembers = canKickMembers
        self.muteOption = muteOption
        self.muteUntil = muteUntil
        self.contactsService = contactsService
        self.onUpdateName = onUpdateName
        self.onUploadAvatar = onUploadAvatar
        self.onInviteRecipient = onInviteRecipient
        self.onKickMember = onKickMember
        self.onSelectMuteOption = onSelectMuteOption
        self.onLeaveRoom = onLeaveRoom
        self.onLoadAvatar = onLoadAvatar
        _editedName = State(initialValue: room.name)
    }

    private var visibleMembers: [RoomMemberItem] {
        members.filter { member in
            if member.userID == currentUserID {
                return false
            }
            let lowerID = member.userID.lowercased()
            if lowerID == EywaGuardPolicy.whatsappBotUserID.lowercased()
                || lowerID.hasPrefix("@whatsappbot:")
                || member.displayName.localizedCaseInsensitiveContains("whatsapp bridge")
            {
                return false
            }
            return true
        }
    }

    private var isGroupChat: Bool {
        visibleMembers.count > 1
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 16) {
                        AvatarView(title: room.name, imageData: roomAvatarData, size: 64)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(room.name)
                                .font(.title3.bold())
                            HStack(spacing: 6) {
                                Image(systemName: room.isEncrypted ? "lock.fill" : "lock.open")
                                    .foregroundStyle(room.isEncrypted ? EywaTheme.pink : .secondary)
                                Text(room.isEncrypted ? "Ende-zu-Ende verschlüsselt" : "Nicht verschlüsselt")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Button("Profilbild ändern") {
                                showAvatarPicker = true
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Chatname") {
                    HStack {
                        TextField("Chatname", text: $editedName)
                        if editedName.trimmingCharacters(in: .whitespacesAndNewlines) != room.name,
                           !editedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        {
                            Button("Speichern") {
                                onUpdateName(editedName.trimmingCharacters(in: .whitespacesAndNewlines))
                            }
                            .controlSize(.small)
                        }
                    }
                }

                Section("Stumm schalten") {
                    ForEach(RoomMuteOption.allCases) { option in
                        Button {
                            onSelectMuteOption(option)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: option.systemImage)
                                    .foregroundStyle(muteOption == option ? EywaTheme.pink : .secondary)
                                    .frame(width: 20)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(option.title)
                                        .foregroundStyle(.primary)
                                    if option == .for8Hours, muteOption == .for8Hours, let muteUntil {
                                        Text("Stumm bis \(muteUntil.formatted(date: .omitted, time: .shortened)) Uhr")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }

                                Spacer()

                                if muteOption == option {
                                    Image(systemName: "checkmark")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(EywaTheme.pink)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                if isGroupChat {
                    Section("Mitglied einladen") {
                        ContactAutocompleteField(
                            query: $inviteQuery,
                            placeholder: "Kontakt oder Telefonnummer eingeben",
                            contactsService: contactsService
                        ) { recipient in
                            onInviteRecipient(recipient)
                            inviteQuery = ""
                        }
                    }

                    Section("Mitglieder (\(visibleMembers.count))") {
                        ForEach(visibleMembers) { member in
                            HStack(spacing: 10) {
                                AvatarView(
                                    title: member.displayName,
                                    imageData: member.avatarURL.flatMap { avatars[$0] },
                                    size: 32
                                )
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(member.displayName)
                                        .font(.body)
                                    Text(member.userID)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if member.isAdminOrMod {
                                    Text("Admin")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(EywaTheme.pinkSoft, in: Capsule())
                                        .foregroundStyle(EywaTheme.pink)
                                }
                                if canKickMembers {
                                    Button(role: .destructive) {
                                        memberToKick = member
                                    } label: {
                                        Image(systemName: "person.badge.minus")
                                            .foregroundStyle(.red)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Aus Gruppe entfernen")
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if canKickMembers {
                                    Button(role: .destructive) {
                                        memberToKick = member
                                    } label: {
                                        Label("Entfernen", systemImage: "person.badge.minus")
                                    }
                                }
                            }
                            .task(id: member.avatarURL) {
                                if let url = member.avatarURL {
                                    onLoadAvatar(url)
                                }
                            }
                        }
                    }
                } else if isLoadingMembers && members.isEmpty {
                    Section {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                }

                Section {
                    Button(role: .destructive) {
                        confirmLeave = true
                    } label: {
                        Label("Chat verlassen", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Chat-Details")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showAvatarPicker,
                allowedContentTypes: [.image],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    onUploadAvatar(url)
                }
            }
            .confirmationDialog(
                "Chat wirklich verlassen?",
                isPresented: $confirmLeave,
                titleVisibility: .visible
            ) {
                Button("Verlassen", role: .destructive) {
                    dismiss()
                    onLeaveRoom()
                }
                Button("Abbrechen", role: .cancel) {}
            }
            .confirmationDialog(
                "\(memberToKick?.displayName ?? "Mitglied") aus der Gruppe entfernen?",
                isPresented: Binding(
                    get: { memberToKick != nil },
                    set: { if !$0 { memberToKick = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let member = memberToKick {
                    Button("Entfernen", role: .destructive) {
                        onKickMember(member)
                        memberToKick = nil
                    }
                }
                Button("Abbrechen", role: .cancel) {
                    memberToKick = nil
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 500)
        #endif
    }
}
