import SwiftUI

struct MessageBubbleView: View {
    let event: TimelineEventItem
    let showSenderHeader: Bool
    let mediaData: Data?
    let mediaFileURL: URL?
    let isLoadingMedia: Bool
    let senderAvatarData: Data?
    let onReply: () -> Void
    let onOpenThread: (() -> Void)?
    let onEdit: () -> Void
    let onRedact: () -> Void
    let onReact: (String) -> Void
    let onVotePoll: ((String) -> Void)?
    let onEndPoll: ((String) -> Void)?
    let onOpenFullscreen: (MediaPresentationItem) -> Void
    let onRequestMedia: (MediaDescriptor) -> Void

    @Environment(\.colorScheme) private var colorScheme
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

                if let summary = event.threadSummary, let onOpenThread {
                    Button(action: onOpenThread) {
                        HStack(spacing: 6) {
                            Image(systemName: "bubble.left.and.bubble.right.fill")
                                .font(.caption2)
                                .foregroundStyle(EywaTheme.pink)
                            Text("\(summary.replyCount) \(summary.replyCount == 1 ? "Antwort" : "Antworten") im Thread")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(EywaTheme.pink)
                            if let latest = summary.latestBody, !latest.isEmpty {
                                Text("· \(latest)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(EywaTheme.pinkSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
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
                        .fill(EywaTheme.pink)
                        .frame(width: 3)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(reply.senderName)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(EywaTheme.pink)
                        Text(reply.body)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    Color.primary.opacity(0.06),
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
            .padding(.horizontal, isMediaOnly ? 4 : 0)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, isMediaOnly ? 0 : 12)
        .padding(.vertical, isMediaOnly ? 0 : 8)
        .background {
            if !isMediaOnly {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(bubbleBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(
                                event.isOwn ? EywaTheme.ownBubbleBorder(for: colorScheme) : Color.clear,
                                lineWidth: 1
                            )
                    )
            }
        }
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
        if isMediaOnly {
            return .clear
        }
        if event.isOwn {
            return EywaTheme.ownBubbleFill(for: colorScheme)
        }
        #if os(macOS)
        return Color(nsColor: .controlBackgroundColor)
        #else
        return Color(uiColor: .secondarySystemBackground)
        #endif
    }

    private var primaryTextColor: Color {
        .primary
    }

    private var metaColor: Color {
        .secondary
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
            VoiceMessageBubbleView(
                descriptor: descriptor,
                fileURL: mediaFileURL,
                isOwn: event.isOwn,
                isLoading: isLoadingMedia
            )
            .task(id: descriptor.cacheKey) {
                onRequestMedia(descriptor)
            }

        case .file(let descriptor):
            HStack(spacing: 10) {
                Image(systemName: "doc.fill")
                    .font(.title2)
                    .foregroundStyle(EywaTheme.pink)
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

        case .poll(let poll):
            pollView(poll)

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

    @ViewBuilder
    private func pollView(_ poll: PollItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.fill")
                    .foregroundStyle(EywaTheme.pink)
                Text(poll.question)
                    .font(.headline)
                    .foregroundStyle(primaryTextColor)
            }

            ForEach(poll.options) { option in
                let fraction = poll.totalVotes > 0 ? Double(option.voteCount) / Double(poll.totalVotes) : 0
                Button {
                    if !poll.hasEnded {
                        onVotePoll?(option.id)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Image(systemName: option.isOwnVote ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(EywaTheme.pink)
                            Text(option.text)
                                .font(.subheadline)
                                .foregroundStyle(primaryTextColor)
                            Spacer()
                            if poll.isDisclosed || poll.hasEnded {
                                Text("\(option.voteCount)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(metaColor)
                            }
                        }
                        if poll.isDisclosed || poll.hasEnded {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(EywaTheme.pink)
                                        .frame(width: max(4, geo.size.width * fraction))
                                }
                            }
                            .frame(height: 6)
                        }
                    }
                    .padding(8)
                    .background(
                        Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(poll.hasEnded)
            }

            HStack {
                Text(
                    poll.hasEnded
                        ? "Beendet · \(poll.totalVotes) Stimmen"
                        : (poll.isDisclosed ? "\(poll.totalVotes) Stimmen" : "Ergebnisse nach Ende sichtbar")
                )
                .font(.caption2)
                .foregroundStyle(metaColor)

                Spacer()

                if event.isOwn && !poll.hasEnded, let onEndPoll {
                    Button("Beenden") {
                        onEndPoll("Umfrage beendet: \(poll.question)")
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
        .frame(minWidth: 230, maxWidth: 320)
    }

    private func formattedText(_ raw: String) -> Text {
        var attributed: AttributedString
        if let md = try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            attributed = md
        } else {
            attributed = AttributedString(raw)
        }

        // Highlight @user and #room mentions as styled pills/badges
        let pattern = #"(?:@[A-Za-z0-9._=\-/]+(?::[A-Za-z0-9.\-]+)?|#[A-Za-z0-9._=\-/]+:[A-Za-z0-9.\-]+)"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let plain = String(attributed.characters)
            let matches = regex.matches(in: plain, range: NSRange(plain.startIndex..., in: plain))
            for match in matches {
                guard let swiftRange = Range(match.range, in: plain),
                      let attrStart = AttributedString.Index(swiftRange.lowerBound, within: attributed),
                      let attrEnd = AttributedString.Index(swiftRange.upperBound, within: attributed)
                else { continue }
                let attrRange = attrStart..<attrEnd
                attributed[attrRange].font = .body.weight(.semibold)
                attributed[attrRange].foregroundColor = EywaTheme.pink
                attributed[attrRange].backgroundColor = EywaTheme.pinkSoft
            }
        }

        return Text(attributed)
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

            if let onOpenThread {
                Button(action: onOpenThread) {
                    Label("Im Thread antworten", systemImage: "bubble.left.and.bubble.right")
                }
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
