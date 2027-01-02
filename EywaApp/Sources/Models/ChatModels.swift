import Foundation

enum RoomMembershipKind: String, Sendable, Equatable, Hashable {
    case joined
    case invited
}

enum RoomMuteOption: String, CaseIterable, Identifiable, Sendable {
    case always
    case for8Hours
    case unmuted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .always: "Immer Stumm schalten"
        case .for8Hours: "8 Stunden Stumm"
        case .unmuted: "Nicht Stumm schalten"
        }
    }

    var systemImage: String {
        switch self {
        case .always: "bell.slash"
        case .for8Hours: "clock"
        case .unmuted: "bell"
        }
    }
}

struct RoomSummaryItem: Identifiable, Sendable, Equatable, Hashable {
    let id: String
    let name: String
    let avatarURL: String?
    let lastMessagePreview: String?
    let lastMessageSender: String?
    let lastMessageTimestamp: Date?
    let unreadNotifications: UInt64
    let unreadHighlights: UInt64
    let unreadMessages: UInt64
    let isDirect: Bool
    let isEncrypted: Bool
    let isMuted: Bool
    let isWhatsAppBridgeRoom: Bool
    let membership: RoomMembershipKind
    let inviterName: String?

    var hasUnread: Bool {
        unreadNotifications > 0 || unreadMessages > 0
    }

    var badgeCount: UInt64 {
        unreadNotifications > 0 ? unreadNotifications : unreadMessages
    }
}

struct ReactionItem: Identifiable, Sendable, Equatable, Hashable {
    var id: String { key }
    let key: String
    let count: Int
    let includesOwnUser: Bool
}

struct ReplyPreview: Sendable, Equatable, Hashable {
    let eventID: String
    let senderName: String
    let body: String
}

enum MessageSendState: Sendable, Equatable, Hashable {
    case sent
    case sending
    case failed(String)
}

struct PollOptionItem: Identifiable, Sendable, Equatable, Hashable {
    let id: String
    let text: String
    let voteCount: Int
    let isOwnVote: Bool
}

struct PollItem: Sendable, Equatable, Hashable {
    let question: String
    let options: [PollOptionItem]
    let totalVotes: Int
    let isDisclosed: Bool
    let hasEnded: Bool
    let maxSelections: Int
}

struct ThreadSummaryInfo: Sendable, Equatable, Hashable {
    let replyCount: UInt64
    let latestSenderName: String?
    let latestBody: String?
}

struct MediaDescriptor: Sendable, Equatable, Hashable {
    let body: String
    let filename: String?
    let mimeType: String?
    let width: Int?
    let height: Int?
    let size: UInt64?
    let durationMs: UInt64?
    let waveform: [Float]
    let cacheKey: String
    let isGIF: Bool
    let isVoice: Bool
}

enum TimelineContentKind: Sendable, Equatable, Hashable {
    case text(body: String, html: String?)
    case emote(body: String, html: String?)
    case notice(body: String, html: String?)
    case image(MediaDescriptor)
    case video(MediaDescriptor)
    case audio(MediaDescriptor)
    case sticker(MediaDescriptor)
    case file(MediaDescriptor)
    case poll(PollItem)
    case redacted
    case unableToDecrypt
    case state(String)
    case unsupported(String)

    var previewText: String {
        switch self {
        case .text(let body, _), .emote(let body, _), .notice(let body, _):
            return body
        case .image(let m):
            return m.body.isEmpty ? "📷 Bild" : "📷 \(m.body)"
        case .video(let m):
            return m.isGIF ? "🎞️ GIF" : "🎬 Video"
        case .audio(let m):
            return m.isVoice ? "🎤 Sprachnachricht" : "🎵 Audio"
        case .sticker:
            return "✨ Sticker"
        case .file(let m):
            return "📎 \(m.filename ?? m.body)"
        case .poll(let p):
            return "📊 \(p.question)"
        case .redacted:
            return "Nachricht gelöscht"
        case .unableToDecrypt:
            return "Nachricht konnte nicht entschlüsselt werden"
        case .state(let text):
            return text
        case .unsupported(let label):
            return label
        }
    }
}

enum TimelineEntryKind: Sendable, Equatable, Hashable {
    case dateDivider(Date)
    case readMarker
    case event(TimelineEventItem)
}

struct TimelineEventItem: Identifiable, Sendable, Equatable, Hashable {
    let id: String
    let eventID: String?
    let transactionID: String?
    let senderID: String
    let senderDisplayName: String
    let senderAvatarURL: String?
    let isOwn: Bool
    let timestamp: Date
    let content: TimelineContentKind
    let reactions: [ReactionItem]
    let replyTo: ReplyPreview?
    let isEdited: Bool
    let sendState: MessageSendState
    let shield: EywaShieldStatus
    let readByNames: [String]
    let threadRootEventID: String?
    let threadSummary: ThreadSummaryInfo?
}

struct RoomMemberItem: Identifiable, Sendable, Equatable, Hashable {
    var id: String { userID }
    let userID: String
    let displayName: String
    let avatarURL: String?
    let membershipLabel: String
    let isAdminOrMod: Bool
}

struct BridgeLogEntry: Identifiable, Sendable, Equatable, Hashable {
    let id: String
    let timestamp: Date
    let senderName: String
    let message: String
    let isOwn: Bool
}

struct TimelineEntry: Identifiable, Sendable, Equatable, Hashable {
    let id: String
    let kind: TimelineEntryKind
}
