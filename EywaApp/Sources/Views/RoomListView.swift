import SwiftUI

struct RoomListView: View {
    let rooms: [RoomSummaryItem]
    let invites: [RoomSummaryItem]
    let avatars: [String: Data]
    let syncStatusText: String?
    @Binding var selectedRoomID: String?
    @Binding var searchText: String
    let onAcceptInvite: (String) -> Void
    let onDeclineInvite: (String) -> Void
    let onCreateRoom: () -> Void
    let onOpenSettings: () -> Void
    let onLoadAvatar: (String) -> Void

    @State private var showUnreadOnly = false

    private var filteredRooms: [RoomSummaryItem] {
        rooms.filter { room in
            if showUnreadOnly && !room.hasUnread {
                return false
            }
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return true }
            return room.name.localizedCaseInsensitiveContains(query)
                || (room.lastMessagePreview?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    var body: some View {
        List(selection: $selectedRoomID) {
            if !invites.isEmpty {
                Section("Einladungen (\(invites.count))") {
                    ForEach(invites) { invite in
                        InviteRow(
                            room: invite,
                            avatarData: invite.avatarURL.flatMap { avatars[$0] },
                            onAccept: { onAcceptInvite(invite.id) },
                            onDecline: { onDeclineInvite(invite.id) }
                        )
                        .task(id: invite.avatarURL) {
                            if let url = invite.avatarURL {
                                onLoadAvatar(url)
                            }
                        }
                    }
                }
            }

            Section {
                if filteredRooms.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "Keine Chats" : "Keine Treffer",
                        systemImage: searchText.isEmpty ? "bubble.left.and.bubble.right" : "magnifyingglass",
                        description: Text(
                            searchText.isEmpty
                                ? "Deine Chats erscheinen hier, sobald die Synchronisation abgeschlossen ist."
                                : "Kein Chat passt zu „\(searchText)“."
                        )
                    )
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(filteredRooms) { room in
                        RoomRow(
                            room: room,
                            avatarData: room.avatarURL.flatMap { avatars[$0] }
                        )
                        .tag(room.id)
                        .task(id: room.avatarURL) {
                            if let url = room.avatarURL {
                                onLoadAvatar(url)
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Chats")
                    Spacer()
                    if let syncStatusText {
                        Text(syncStatusText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $searchText, prompt: "Chats durchsuchen")
        .navigationTitle("Eywa!")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button(action: onCreateRoom) {
                    Image(systemName: "square.and.pencil")
                }
                .help("Neuer Chat")
            }
            ToolbarItem(placement: .automatic) {
                Button {
                    showUnreadOnly.toggle()
                } label: {
                    Image(systemName: showUnreadOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .help(showUnreadOnly ? "Alle Chats anzeigen" : "Nur ungelesene Chats")
            }
            ToolbarItem(placement: .automatic) {
                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape")
                }
                .help("Einstellungen")
            }
        }
    }
}

private struct RoomRow: View {
    let room: RoomSummaryItem
    let avatarData: Data?

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(title: room.name, imageData: avatarData, size: 42)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(room.name)
                        .font(.body.weight(room.hasUnread ? .semibold : .regular))
                        .lineLimit(1)
                    if room.isEncrypted {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if let date = room.lastMessageTimestamp {
                        Text(Self.formatTimestamp(date))
                            .font(.caption2)
                            .foregroundStyle(room.hasUnread ? EywaTheme.pink : .secondary)
                    }
                }

                HStack(spacing: 6) {
                    Text(previewLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if room.badgeCount > 0 {
                        Text(room.badgeCount > 99 ? "99+" : "\(room.badgeCount)")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                room.unreadHighlights > 0 ? Color.red : EywaTheme.pink,
                                in: Capsule()
                            )
                    }
                }
            }
        }
        .padding(.vertical, 3)
    }

    private var previewLine: String {
        guard let preview = room.lastMessagePreview, !preview.isEmpty else {
            return "Noch keine Nachrichten"
        }
        if let sender = room.lastMessageSender, !sender.isEmpty, !room.isDirect {
            return "\(sender): \(preview)"
        }
        return preview
    }

    private static func formatTimestamp(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) {
            return "Gestern"
        }
        return date.formatted(date: .numeric, time: .omitted)
    }
}

private struct InviteRow: View {
    let room: RoomSummaryItem
    let avatarData: Data?
    let onAccept: () -> Void
    let onDecline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                AvatarView(title: room.name, imageData: avatarData, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(room.name)
                        .font(.headline)
                        .lineLimit(1)
                    if let inviter = room.inviterName {
                        Text("Eingeladen von \(inviter)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            HStack(spacing: 8) {
                Button("Annehmen", action: onAccept)
                    .buttonStyle(.borderedProminent)
                    .tint(EywaTheme.pink)
                    .controlSize(.small)
                Button("Ablehnen", role: .destructive, action: onDecline)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
    }
}
