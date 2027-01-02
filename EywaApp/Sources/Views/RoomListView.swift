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

    private enum RoomFilterMode: String, CaseIterable, Identifiable {
        case all
        case unreadOnly

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: "Alle anzeigen"
            case .unreadOnly: "Nur ungelesene anzeigen"
            }
        }
    }

    private enum RoomSortOrder: String, CaseIterable, Identifiable {
        case activity
        case alphabetical

        var id: String { rawValue }

        var title: String {
            switch self {
            case .activity: "Nach Aktivität"
            case .alphabetical: "Alphabetisch"
            }
        }
    }

    @State private var filterMode: RoomFilterMode = .all
    @AppStorage("eywa.roomSortOrder") private var sortOrder: RoomSortOrder = .activity
    @State private var showFilterPopover = false

    private var isFilterOrSortActive: Bool {
        filterMode != .all || sortOrder != .activity
    }

    private var displayedRooms: [RoomSummaryItem] {
        let filtered = rooms.filter { room in
            if filterMode == .unreadOnly && !room.hasUnread {
                return false
            }
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return true }
            return room.name.localizedCaseInsensitiveContains(query)
                || (room.lastMessagePreview?.localizedCaseInsensitiveContains(query) ?? false)
        }

        switch sortOrder {
        case .activity:
            return filtered
        case .alphabetical:
            return filtered.sorted { lhs, rhs in
                let comparison = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if comparison != .orderedSame {
                    return comparison == .orderedAscending
                }
                return lhs.id < rhs.id
            }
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
                if displayedRooms.isEmpty {
                    if !searchText.isEmpty {
                        ContentUnavailableView {
                            Label("Keine Treffer", systemImage: "magnifyingglass")
                        } description: {
                            Text(
                                filterMode == .unreadOnly
                                    ? "Kein ungelesener Chat passt zu „\(searchText)“ (Filter „Nur ungelesene“ ist aktiv)."
                                    : "Kein Chat passt zu „\(searchText)“."
                            )
                        } actions: {
                            if filterMode == .unreadOnly {
                                Button("Alle anzeigen") {
                                    filterMode = .all
                                }
                                .buttonStyle(.bordered)
                                .tint(EywaTheme.pink)
                            }
                        }
                        .listRowSeparator(.hidden)
                    } else if filterMode == .unreadOnly {
                        ContentUnavailableView {
                            Label("Keine ungelesenen Chats", systemImage: "checkmark.circle")
                        } description: {
                            Text("Der Filter „Nur ungelesene anzeigen“ ist aktiv und alle deine Chats sind gelesen.")
                        } actions: {
                            Button("Alle anzeigen") {
                                filterMode = .all
                            }
                            .buttonStyle(.bordered)
                            .tint(EywaTheme.pink)
                        }
                        .listRowSeparator(.hidden)
                    } else {
                        ContentUnavailableView(
                            "Keine Chats",
                            systemImage: "bubble.left.and.bubble.right",
                            description: Text("Deine Chats erscheinen hier, sobald die Synchronisation abgeschlossen ist.")
                        )
                        .listRowSeparator(.hidden)
                    }
                } else {
                    ForEach(displayedRooms) { room in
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
                    Text(filterMode == .unreadOnly ? "Ungelesene Chats" : "Chats")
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
            ToolbarItemGroup(placement: .primaryAction) {
                Button(action: onCreateRoom) {
                    Image(systemName: "square.and.pencil")
                        .offset(y: -1)
                }
                .help("Neuer Chat")

                Button {
                    showFilterPopover.toggle()
                } label: {
                    Image(systemName: isFilterOrSortActive
                          ? "line.3.horizontal.decrease.circle.fill"
                          : "line.3.horizontal.decrease.circle")
                }
                .tint(isFilterOrSortActive ? EywaTheme.pink : nil)
                .help("Filtern & Sortieren")
                .popover(isPresented: $showFilterPopover, arrowEdge: .top) {
                    filterAndSortPopover
                        .presentationCompactAdaptation(.popover)
                }

                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape")
                }
                .help("Einstellungen")
            }
        }
    }

    private var filterAndSortPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Anzeige")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)

                ForEach(RoomFilterMode.allCases) { mode in
                    popoverOptionRow(
                        title: mode.title,
                        isSelected: filterMode == mode
                    ) {
                        filterMode = mode
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text("Sortierung")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)

                ForEach(RoomSortOrder.allCases) { order in
                    popoverOptionRow(
                        title: order.title,
                        isSelected: sortOrder == order
                    ) {
                        sortOrder = order
                    }
                }
            }
        }
        .padding(12)
        .frame(minWidth: 230)
    }

    private func popoverOptionRow(
        title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(EywaTheme.pink)
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 14)

                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                isSelected ? EywaTheme.pink.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                    if room.isMuted {
                        Image(systemName: "bell.slash.fill")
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
