import SwiftUI

struct ThreadSheetView: View {
    let rootEvent: TimelineEventItem
    let entries: [TimelineEntry]
    let mediaDataCache: [String: Data]
    let mediaFileURLCache: [String: URL]
    let loadingMediaKeys: Set<String>
    let senderAvatars: [String: Data]
    let onSendReply: (String) -> Void
    let onToggleReaction: (_ eventID: String, _ key: String) -> Void
    let onVotePoll: (_ pollEventID: String, _ answerID: String) -> Void
    let onEndPoll: (_ pollEventID: String, _ fallbackText: String) -> Void
    let onRequestMedia: (MediaDescriptor) -> Void
    let onLoadAvatar: (String) -> Void
    let onClose: () -> Void

    @State private var draftText = ""
    @State private var fullscreenMedia: MediaPresentationItem?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(entries) { entry in
                                switch entry.kind {
                                case .dateDivider(let date):
                                    Text(date.formatted(date: .abbreviated, time: .omitted))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.vertical, 6)
                                case .readMarker:
                                    EmptyView()
                                case .event(let event):
                                    let key = mediaKey(for: event.content)
                                    MessageBubbleView(
                                        event: event,
                                        showSenderHeader: !event.isOwn,
                                        mediaData: key.flatMap { mediaDataCache[$0] },
                                        mediaFileURL: key.flatMap { mediaFileURLCache[$0] },
                                        isLoadingMedia: key.map { loadingMediaKeys.contains($0) } ?? false,
                                        senderAvatarData: event.senderAvatarURL.flatMap { senderAvatars[$0] },
                                        onReply: {},
                                        onOpenThread: nil,
                                        onEdit: {},
                                        onRedact: {},
                                        onReact: { emoji in
                                            if let eid = event.eventID {
                                                onToggleReaction(eid, emoji)
                                            }
                                        },
                                        onVotePoll: { answerID in
                                            if let eid = event.eventID {
                                                onVotePoll(eid, answerID)
                                            }
                                        },
                                        onEndPoll: { text in
                                            if let eid = event.eventID {
                                                onEndPoll(eid, text)
                                            }
                                        },
                                        onOpenFullscreen: { fullscreenMedia = $0 },
                                        onRequestMedia: onRequestMedia
                                    )
                                    .id(entry.id)
                                    .task(id: event.senderAvatarURL) {
                                        if let url = event.senderAvatarURL {
                                            onLoadAvatar(url)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    .defaultScrollAnchor(.bottom)
                    .onChange(of: entries.last?.id) { _, lastID in
                        if let lastID {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }

                Divider()

                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Im Thread antworten…", text: $draftText, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...4)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .frame(minHeight: 38)
                        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                        .onSubmit(send)

                    Button(action: send) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(canSend ? EywaTheme.pink : .secondary.opacity(0.4))
                            .frame(width: 38, height: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .navigationTitle("Thread")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen", action: onClose)
                }
            }
            .sheet(item: $fullscreenMedia) { item in
                FullscreenMediaView(item: item)
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
    }

    private var canSend: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSendReply(trimmed)
        draftText = ""
    }

    private func mediaKey(for content: TimelineContentKind) -> String? {
        switch content {
        case .image(let m), .video(let m), .audio(let m), .sticker(let m), .file(let m):
            return m.cacheKey
        default:
            return nil
        }
    }
}
