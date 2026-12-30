import SwiftUI

struct MessageBubbleView: View {
    let event: TimelineEventItem
    let showSenderHeader: Bool
    let mediaData: Data?
    let mediaFileURL: URL?
    let isLoadingMedia: Bool
    let senderAvatarData: Data?
    let onReply: () -> Void
    let onEdit: () -> Void
    let onRedact: () -> Void
    let onReact: (String) -> Void
    let onOpenFullscreen: (MediaPresentationItem) -> Void
    let onRequestMedia: (MediaDescriptor) -> Void

    @State private var showShieldPopover = false

    private static let quickReactions = ["👍", "❤️", "😂", "😮", "😢", "🙏"]

    var body: some View {
        switch event.content {
        case .state(let text):
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(.quaternary.opacity(0.45), in: Capsule())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)

        default:
            messageRow
        }
    }

    private var messageRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if event.isOwn {
                Spacer(minLength: 48)
            } else {
                if showSenderHeader {
                    AvatarView(title: event.senderDisplayName, imageData: senderAvatarData, size: 28)
                } else {
                    Color.clear.frame(width: 28, height: 1)
                }
            }

            VStack(alignment: event.isOwn ? .trailing : .leading, spacing: 4) {
                if !event.isOwn && showSenderHeader {
                    Text(event.senderDisplayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }

                bubbleContainer
                    .contextMenu {
                        contextMenuItems
                    }

                if !event.reactions.isEmpty {
                    reactionsBar
                }
            }

            if !event.isOwn {
                Spacer(minLength: 48)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var bubbleContainer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let reply = event.replyTo {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(event.isOwn ? Color.white.opacity(0.75) : EywaTheme.pink)
                        .frame(width: 3)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(reply.senderName)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(event.isOwn ? .white.opacity(0.9) : EywaTheme.pink)
                        Text(reply.body)
                            .font(.caption)
                            .foregroundStyle(event.isOwn ? .white.opacity(0.8) : .secondary)
                            .lineLimit(2)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    (event.isOwn ? Color.black.opacity(0.15) : Color.primary.opacity(0.06)),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
            }

            contentBody

            HStack(spacing: 5) {
                if event.shield.isVisible {
                    Button {
                        showShieldPopover.toggle()
                    } label: {
                        Image(systemName: shieldIconName)
                            .font(.caption2)
                            .foregroundStyle(shieldColor)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showShieldPopover) {
                        shieldPopoverContent
                            .padding(14)
                            .frame(maxWidth: 280)
                    }
                }

                if event.isEdited {
                    Text("bearbeitet")
                        .font(.caption2)
                        .foregroundStyle(metaColor)
                }

                Text(event.timestamp.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(metaColor)

                if event.isOwn {
                    sendStateView
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, isMediaOnly ? 6 : 12)
        .padding(.vertical, isMediaOnly ? 6 : 8)
        .background(bubbleBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var isMediaOnly: Bool {
        switch event.content {
        case .image, .video, .sticker:
            return true
        default:
            return false
        }
    }

    private var bubbleBackground: Color {
        if case .sticker = event.content {
            return .clear
        }
        if event.isOwn {
            return EywaTheme.pink
        }
        #if os(macOS)
        return Color(nsColor: .controlBackgroundColor)
        #else
        return Color(uiColor: .secondarySystemBackground)
        #endif
    }

    private var primaryTextColor: Color {
        event.isOwn ? .white : .primary
    }

    private var metaColor: Color {
        event.isOwn ? .white.opacity(0.75) : .secondary
    }

    @ViewBuilder
    private var contentBody: some View {
        switch event.content {
        case .text(let body, _):
            formattedText(body)
                .foregroundStyle(primaryTextColor)
                .textSelection(.enabled)

        case .emote(let body, _):
            Text("* \(event.senderDisplayName) \(body)")
                .italic()
                .foregroundStyle(primaryTextColor)
                .textSelection(.enabled)

        case .notice(let body, _):
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle")
                    .foregroundStyle(metaColor)
                formattedText(body)
                    .foregroundStyle(primaryTextColor)
            }
            .textSelection(.enabled)

        case .image(let descriptor), .sticker(let descriptor):
            InlineImageView(
                data: mediaData,
                descriptor: descriptor,
                maxWidth: 280,
                maxHeight: 300,
                isLoading: isLoadingMedia
            ) {
                if let url = mediaFileURL {
                    onOpenFullscreen(
                        MediaPresentationItem(
                            title: descriptor.filename ?? descriptor.body,
                            fileURL: url,
                            isVideo: false,
                            isGIF: descriptor.isGIF
                        )
                    )
                }
            }
            .task(id: descriptor.cacheKey) {
                onRequestMedia(descriptor)
            }

        case .video(let descriptor):
            InlineVideoView(
                fileURL: mediaFileURL,
                descriptor: descriptor,
                maxWidth: 300,
                maxHeight: 300,
                isLoading: isLoadingMedia
            ) {
                if let url = mediaFileURL {
                    onOpenFullscreen(
                        MediaPresentationItem(
                            title: descriptor.filename ?? descriptor.body,
                            fileURL: url,
                            isVideo: true,
                            isGIF: descriptor.isGIF
                        )
                    )
                }
            }
            .task(id: descriptor.cacheKey) {
                onRequestMedia(descriptor)
            }

        case .audio(let descriptor):
            HStack(spacing: 10) {
                Image(systemName: descriptor.isVoice ? "waveform.circle.fill" : "music.note")
                    .font(.title2)
                    .foregroundStyle(event.isOwn ? .white : EywaTheme.pink)
                VStack(alignment: .leading, spacing: 2) {
                    Text(descriptor.isVoice ? "Sprachnachricht" : (descriptor.filename ?? descriptor.body))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(primaryTextColor)
                    if let ms = descriptor.durationMs {
                        Text(Self.formatDuration(ms: ms))
                            .font(.caption)
                            .foregroundStyle(metaColor)
                    } else {
                        Text(descriptor.mimeType ?? "Audio")
                            .font(.caption)
                            .foregroundStyle(metaColor)
                    }
                }
                Spacer(minLength: 8)
                if let url = mediaFileURL {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(primaryTextColor)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(minWidth: 180)
            .task(id: descriptor.cacheKey) {
                onRequestMedia(descriptor)
            }

        case .file(let descriptor):
            HStack(spacing: 10) {
                Image(systemName: "doc.fill")
                    .font(.title2)
                    .foregroundStyle(event.isOwn ? .white : EywaTheme.pink)
                VStack(alignment: .leading, spacing: 2) {
                    Text(descriptor.filename ?? descriptor.body)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(primaryTextColor)
                        .lineLimit(2)
                    if let size = descriptor.size {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(metaColor)
                    }
                }
                Spacer(minLength: 8)
                if let url = mediaFileURL {
                    ShareLink(item: url) {
                        Image(systemName: "arrow.down.circle")
                            .foregroundStyle(primaryTextColor)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(minWidth: 180)
            .task(id: descriptor.cacheKey) {
                onRequestMedia(descriptor)
            }

        case .redacted:
            Label("Nachricht gelöscht", systemImage: "trash")
                .font(.callout.italic())
                .foregroundStyle(metaColor)

        case .unableToDecrypt:
            VStack(alignment: .leading, spacing: 4) {
                Label("Nicht entschlüsselbar", systemImage: "lock.slash")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(primaryTextColor)
                Text("Falls WhatsApp vor der ersten Anmeldung gekoppelt wurde, hilft ein erneutes Koppeln im Eywa-Dashboard.")
                    .font(.caption)
                    .foregroundStyle(metaColor)
            }

        case .state(let text):
            Text(text)
                .font(.caption)
                .foregroundStyle(metaColor)

        case .unsupported(let label):
            Text(label)
                .font(.callout.italic())
                .foregroundStyle(metaColor)
        }
    }

    private func formattedText(_ raw: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(raw)
    }

    @ViewBuilder
    private var sendStateView: some View {
        switch event.sendState {
        case .sending:
            ProgressView()
                .controlSize(.mini)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(.yellow)
        case .sent:
            Image(systemName: event.readByNames.isEmpty ? "checkmark" : "checkmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(metaColor)
        }
    }

    private var reactionsBar: some View {
        HStack(spacing: 4) {
            ForEach(event.reactions) { reaction in
                Button {
                    onReact(reaction.key)
                } label: {
                    HStack(spacing: 3) {
                        Text(reaction.key)
                        if reaction.count > 1 {
                            Text("\(reaction.count)")
                                .font(.caption2.weight(.semibold))
                        }
                    }
                    .font(.caption)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        reaction.includesOwnUser ? EywaTheme.pinkSoft : Color.secondary.opacity(0.14),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(reaction.includesOwnUser ? EywaTheme.pink : Color.clear, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var contextMenuItems: some View {
        if event.eventID != nil {
            Button(action: onReply) {
                Label("Antworten", systemImage: "arrowshape.turn.up.left")
            }

            Menu("Reagieren") {
                ForEach(Self.quickReactions, id: \.self) { emoji in
                    Button(emoji) {
                        onReact(emoji)
                    }
                }
            }
        }

        if case .text(let body, _) = event.content {
            Button {
                copyToPasteboard(body)
            } label: {
                Label("Kopieren", systemImage: "doc.on.doc")
            }

            if event.isOwn && event.eventID != nil {
                Button(action: onEdit) {
                    Label("Bearbeiten", systemImage: "pencil")
                }
            }
        }

        if event.isOwn && event.eventID != nil {
            Divider()
            Button(role: .destructive, action: onRedact) {
                Label("Löschen", systemImage: "trash")
            }
        }
    }

    private var shieldIconName: String {
        switch event.shield {
        case .none: return ""
        case .info: return "info.circle"
        case .warning: return "exclamationmark.shield.fill"
        case .unableToDecrypt: return "lock.slash.fill"
        }
    }

    private var shieldColor: Color {
        switch event.shield {
        case .none: return .clear
        case .info: return .secondary
        case .warning: return .orange
        case .unableToDecrypt: return .red
        }
    }

    @ViewBuilder
    private var shieldPopoverContent: some View {
        switch event.shield {
        case .none:
            EmptyView()
        case .info(let title, let detail), .warning(let title, let detail):
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
        case .unableToDecrypt(let detail):
            VStack(alignment: .leading, spacing: 6) {
                Text("Nicht entschlüsselbar").font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func copyToPasteboard(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    private static func formatDuration(ms: UInt64) -> String {
        let totalSeconds = Int(ms / 1000)
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}
