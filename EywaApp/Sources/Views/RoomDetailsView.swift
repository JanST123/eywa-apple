import SwiftUI
import UniformTypeIdentifiers

struct RoomDetailsView: View {
    let room: RoomSummaryItem
    let topic: String?
    let roomAvatarData: Data?
    let members: [RoomMemberItem]
    let avatars: [String: Data]
    let isLoadingMembers: Bool

    let onUpdateName: (String) -> Void
    let onUpdateTopic: (String) -> Void
    let onUploadAvatar: (URL) -> Void
    let onInviteUser: (String) -> Void
    let onLeaveRoom: () -> Void
    let onLoadAvatar: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var editedName: String
    @State private var editedTopic: String
    @State private var inviteUserID: String = ""
    @State private var showAvatarPicker: Bool = false
    @State private var confirmLeave: Bool = false

    init(
        room: RoomSummaryItem,
        topic: String?,
        roomAvatarData: Data?,
        members: [RoomMemberItem],
        avatars: [String: Data],
        isLoadingMembers: Bool,
        onUpdateName: @escaping (String) -> Void,
        onUpdateTopic: @escaping (String) -> Void,
        onUploadAvatar: @escaping (URL) -> Void,
        onInviteUser: @escaping (String) -> Void,
        onLeaveRoom: @escaping () -> Void,
        onLoadAvatar: @escaping (String) -> Void
    ) {
        self.room = room
        self.topic = topic
        self.roomAvatarData = roomAvatarData
        self.members = members
        self.avatars = avatars
        self.isLoadingMembers = isLoadingMembers
        self.onUpdateName = onUpdateName
        self.onUpdateTopic = onUpdateTopic
        self.onUploadAvatar = onUploadAvatar
        self.onInviteUser = onInviteUser
        self.onLeaveRoom = onLeaveRoom
        self.onLoadAvatar = onLoadAvatar
        _editedName = State(initialValue: room.name)
        _editedTopic = State(initialValue: topic ?? "")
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

                Section("Name & Thema") {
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

                    HStack {
                        TextField("Thema", text: $editedTopic)
                        if editedTopic.trimmingCharacters(in: .whitespacesAndNewlines) != (topic ?? "") {
                            Button("Speichern") {
                                onUpdateTopic(editedTopic.trimmingCharacters(in: .whitespacesAndNewlines))
                            }
                            .controlSize(.small)
                        }
                    }
                }

                Section("Mitglied einladen") {
                    HStack {
                        TextField("@benutzer:eywa.chat", text: $inviteUserID)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                        Button("Einladen") {
                            let clean = inviteUserID.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !clean.isEmpty else { return }
                            onInviteUser(clean)
                            inviteUserID = ""
                        }
                        .disabled(inviteUserID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section("Mitglieder (\(members.count))") {
                    if isLoadingMembers && members.isEmpty {
                        ProgressView()
                    } else {
                        ForEach(members) { member in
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
                            }
                            .task(id: member.avatarURL) {
                                if let url = member.avatarURL {
                                    onLoadAvatar(url)
                                }
                            }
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
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 500)
        #endif
    }
}
