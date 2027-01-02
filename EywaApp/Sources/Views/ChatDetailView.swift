import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum ComposerMode: Equatable {
    case normal
    case replying(to: TimelineEventItem)
    case editing(event: TimelineEventItem)
}

struct ChatDetailView: View {
    let room: RoomSummaryItem
    let roomAvatarData: Data?
    let entries: [TimelineEntry]
    let roomMembers: [RoomMemberItem]
    let typingUsers: [String]
    let canPaginateBackwards: Bool
    let isPaginating: Bool
    let mediaDataCache: [String: Data]
    let mediaFileURLCache: [String: URL]
    let loadingMediaKeys: Set<String>
    let senderAvatars: [String: Data]

    let onSendText: (_ text: String, _ replyToEventID: String?) -> Void
    let onEditText: (_ eventID: String, _ newText: String) -> Void
    let onRedact: (_ eventID: String) -> Void
    let onToggleReaction: (_ eventID: String, _ key: String) -> Void
    let onOpenThread: (_ rootEvent: TimelineEventItem) -> Void
    let onCreatePoll: (_ question: String, _ answers: [String], _ isDisclosed: Bool) -> Void
    let onVotePoll: (_ pollEventID: String, _ answerID: String) -> Void
    let onEndPoll: (_ pollEventID: String, _ fallbackText: String) -> Void
    let onSendFile: (_ fileURL: URL) -> Void
    let onSendVoiceMessage: (_ fileURL: URL, _ duration: TimeInterval, _ waveform: [Float]) -> Void
    let onSendGIF: (_ item: GIFSearchResult) -> Void
    let onSendSticker: (_ sticker: EywaStickerItem) -> Void
    let onOpenSettings: () -> Void
    let onPaginateBackwards: () -> Void
    let onTypingChanged: (_ isTyping: Bool) -> Void
    let onMarkRead: () -> Void
    let onRequestMedia: (_ descriptor: MediaDescriptor) -> Void
    let onLoadAvatar: (_ mxcURL: String) -> Void
    let onOpenRoomDetails: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var draftText: String = ""
    @State private var composerMode: ComposerMode = .normal
    @State private var showFileImporter: Bool = false
    @State private var showPhotosPicker: Bool = false
    @State private var showAttachmentPopover: Bool = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showCreatePoll: Bool = false
    @State private var showStickerGIFPicker: Bool = false
    @State private var showInChatSearch: Bool = false
    @State private var inChatSearchQuery: String = ""
    @State private var fullscreenMedia: MediaPresentationItem?
    @State private var voiceRecorder = VoiceMessageRecorder()
    @State private var lastTypingSent: Bool = false
    @State private var typingResetTask: Task<Void, Never>?

    private var displayedEntries: [TimelineEntry] {
        let query = inChatSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard showInChatSearch && !query.isEmpty else { return entries }
        return entries.filter { entry in
            guard case .event(let event) = entry.kind else { return false }
            return event.content.previewText.localizedCaseInsensitiveContains(query)
                || event.senderDisplayName.localizedCaseInsensitiveContains(query)
        }
    }

    private var activeMentionSuggestions: [RoomMemberItem] {
        guard let atIndex = draftText.lastIndex(of: "@") else { return [] }
        let suffix = String(draftText[draftText.index(after: atIndex)...])
        guard !suffix.contains(" "), !suffix.contains("\n") else { return [] }
        if suffix.isEmpty {
            return Array(roomMembers.prefix(6))
        }
        return Array(
            roomMembers.filter {
                $0.displayName.localizedCaseInsensitiveContains(suffix)
                    || $0.userID.localizedCaseInsensitiveContains(suffix)
            }.prefix(6)
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            if showInChatSearch {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Im Chat suchen…", text: $inChatSearchQuery)
                        .textFieldStyle(.plain)
                    if !inChatSearchQuery.isEmpty {
                        Text("\(displayedEntries.count) Treffer")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        inChatSearchQuery = ""
                        showInChatSearch = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.quaternary.opacity(0.35))
                Divider()
            }

            timelineList
            if !typingUsers.isEmpty {
                typingBanner
            }
            Divider()
            composerArea
        }
        .navigationTitle(room.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    showInChatSearch.toggle()
                    if !showInChatSearch { inChatSearchQuery = "" }
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .help("Im Chat suchen")
            }
            ToolbarItem(placement: .automatic) {
                Button(action: onOpenRoomDetails) {
                    HStack(spacing: 6) {
                        if room.isEncrypted {
                            Image(systemName: "lock.fill")
                                .font(.caption)
                                .foregroundStyle(EywaTheme.pink)
                        }
                        AvatarView(title: room.name, imageData: roomAvatarData, size: 26)
                    }
                }
                .buttonStyle(.plain)
                .help("Chat-Details & Mitglieder")
            }
        }
        .sheet(item: $fullscreenMedia) { item in
            FullscreenMediaView(item: item)
        }
        .sheet(isPresented: $showCreatePoll) {
            CreatePollSheet { question, answers, isDisclosed in
                onCreatePoll(question, answers, isDisclosed)
            }
        }
        .sheet(isPresented: $showStickerGIFPicker) {
            GIFAndStickerPickerView(
                onSelectGIF: onSendGIF,
                onSelectSticker: onSendSticker,
                onOpenSettings: onOpenSettings
            )
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.image, .movie, .mpeg4Movie, .gif, .pdf, .data],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                onSendFile(url)
            }
        }
        .photosPicker(
            isPresented: $showPhotosPicker,
            selection: $selectedPhotoItem,
            matching: .any(of: [.images, .videos])
        )
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            selectedPhotoItem = nil
            Task {
                await handlePickedPhotoItem(newItem)
            }
        }
        .onChange(of: room.id) { _, _ in
            draftText = ""
            composerMode = .normal
            stopTyping()
        }
        .onAppear {
            markReadIfVisible()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                markReadIfVisible()
            }
        }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            markReadIfVisible()
        }
        #endif
        .onDisappear {
            stopTyping()
        }
    }

    private var timelineList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    if canPaginateBackwards {
                        Button(action: onPaginateBackwards) {
                            HStack(spacing: 6) {
                                if isPaginating {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Text(isPaginating ? "Lade ältere Nachrichten…" : "Ältere Nachrichten laden")
                                    .font(.caption)
                            }
                            .padding(.vertical, 8)
                            .padding(.horizontal, 14)
                            .background(.quaternary.opacity(0.45), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(isPaginating)
                        .padding(.top, 12)
                        .padding(.bottom, 6)
                    }

                    ForEach(Array(displayedEntries.enumerated()), id: \.element.id) { index, entry in
                        switch entry.kind {
                        case .dateDivider(let date):
                            Text(Self.formatDateDivider(date))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 4)
                                .background(.quaternary.opacity(0.5), in: Capsule())
                                .padding(.vertical, 8)

                        case .readMarker:
                            HStack(spacing: 8) {
                                VStack { Divider() }
                                Text("Neue Nachrichten")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(EywaTheme.pink)
                                VStack { Divider() }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)

                        case .event(let event):
                            let showHeader = shouldShowSenderHeader(at: index, event: event)
                            let mediaKey = mediaKey(for: event.content)
                            MessageBubbleView(
                                event: event,
                                showSenderHeader: showHeader,
                                mediaData: mediaKey.flatMap { mediaDataCache[$0] },
                                mediaFileURL: mediaKey.flatMap { mediaFileURLCache[$0] },
                                isLoadingMedia: mediaKey.map { loadingMediaKeys.contains($0) } ?? false,
                                senderAvatarData: event.senderAvatarURL.flatMap { senderAvatars[$0] },
                                onReply: {
                                    composerMode = .replying(to: event)
                                },
                                onOpenThread: event.eventID != nil ? { onOpenThread(event) } : nil,
                                onEdit: {
                                    if case .text(let body, _) = event.content {
                                        draftText = body
                                        composerMode = .editing(event: event)
                                    }
                                },
                                onRedact: {
                                    if let eventID = event.eventID {
                                        onRedact(eventID)
                                    }
                                },
                                onReact: { emoji in
                                    if let eventID = event.eventID {
                                        onToggleReaction(eventID, emoji)
                                    }
                                },
                                onVotePoll: { answerID in
                                    if let eventID = event.eventID {
                                        onVotePoll(eventID, answerID)
                                    }
                                },
                                onEndPoll: { fallbackText in
                                    if let eventID = event.eventID {
                                        onEndPoll(eventID, fallbackText)
                                    }
                                },
                                onOpenFullscreen: { presentation in
                                    fullscreenMedia = presentation
                                },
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

                    Color.clear
                        .frame(height: 8)
                        .id("timeline-bottom")
                }
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: entries.last?.id) { _, lastID in
                if let lastID {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                    markReadIfVisible()
                }
            }
        }
    }

    private var typingBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: "ellipsis.bubble")
                .font(.caption)
                .foregroundStyle(EywaTheme.pink)
            Text(typingText)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
    }

    private var typingText: String {
        switch typingUsers.count {
        case 0:
            return ""
        case 1:
            return "\(typingUsers[0]) schreibt…"
        case 2:
            return "\(typingUsers[0]) und \(typingUsers[1]) schreiben…"
        default:
            return "Mehrere Personen schreiben…"
        }
    }

    private var composerArea: some View {
        VStack(spacing: 0) {
            if !activeMentionSuggestions.isEmpty && !voiceRecorder.isRecording {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(activeMentionSuggestions) { member in
                            Button {
                                insertMention(member)
                            } label: {
                                HStack(spacing: 6) {
                                    AvatarView(
                                        title: member.displayName,
                                        imageData: member.avatarURL.flatMap { senderAvatars[$0] },
                                        size: 20
                                    )
                                    Text(member.displayName)
                                        .font(.caption.weight(.medium))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(EywaTheme.pinkSoft, in: Capsule())
                                .foregroundStyle(EywaTheme.pink)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                }
                Divider()
            }

            switch composerMode {
            case .normal:
                EmptyView()
            case .replying(let event):
                composerContextBanner(
                    icon: "arrowshape.turn.up.left.fill",
                    title: "Antwort an \(event.senderDisplayName)",
                    subtitle: event.content.previewText
                )
            case .editing(let event):
                composerContextBanner(
                    icon: "pencil",
                    title: "Nachricht bearbeiten",
                    subtitle: event.content.previewText
                )
            }

            if voiceRecorder.isRecording {
                voiceRecordingBar
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    #if os(macOS)
                    Button {
                        showAttachmentPopover.toggle()
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(EywaTheme.pink)
                            .frame(width: 38, height: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Anhang, Sticker, GIF oder Umfrage hinzufügen")
                    .popover(isPresented: $showAttachmentPopover, arrowEdge: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            attachmentPopoverRow("Foto oder Video aus Mediathek", icon: "photo.on.rectangle.angled") {
                                showAttachmentPopover = false
                                showPhotosPicker = true
                            }
                            attachmentPopoverRow("Datei auswählen", icon: "doc") {
                                showAttachmentPopover = false
                                showFileImporter = true
                            }
                            attachmentPopoverRow("Sticker & GIFs", icon: "face.smiling") {
                                showAttachmentPopover = false
                                showStickerGIFPicker = true
                            }
                            attachmentPopoverRow("Umfrage erstellen", icon: "chart.bar.fill") {
                                showAttachmentPopover = false
                                showCreatePoll = true
                            }
                        }
                        .padding(8)
                        .frame(minWidth: 230)
                    }
                    #else
                    Menu {
                        Button {
                            showPhotosPicker = true
                        } label: {
                            Label("Foto oder Video aus Mediathek", systemImage: "photo.on.rectangle.angled")
                        }
                        Button {
                            showFileImporter = true
                        } label: {
                            Label("Datei auswählen", systemImage: "doc")
                        }
                        Button {
                            showStickerGIFPicker = true
                        } label: {
                            Label("Sticker & GIFs", systemImage: "face.smiling")
                        }
                        Button {
                            showCreatePoll = true
                        } label: {
                            Label("Umfrage erstellen", systemImage: "chart.bar.fill")
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(EywaTheme.pink)
                            .frame(width: 38, height: 38)
                            .contentShape(Rectangle())
                    }
                    #endif

                    Button {
                        showStickerGIFPicker = true
                    } label: {
                        Image(systemName: "face.smiling")
                            .font(.system(size: 24))
                            .foregroundStyle(.secondary)
                            .frame(width: 38, height: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Sticker & GIFs")

                    TextField("Nachricht schreiben…", text: $draftText, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...5)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .frame(minHeight: 38)
                        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                        .onSubmit {
                            sendCurrentMessage()
                        }
                        .onChange(of: draftText) { _, newValue in
                            handleTypingUpdate(text: newValue)
                        }

                    if canSend || isEditing {
                        Button(action: sendCurrentMessage) {
                            Image(systemName: isEditing ? "checkmark.circle.fill" : "arrow.up.circle.fill")
                                .font(.system(size: 28))
                                .foregroundStyle(canSend ? EywaTheme.pink : .secondary.opacity(0.4))
                                .frame(width: 38, height: 38)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!canSend)
                        .help(isEditing ? "Änderung speichern" : "Senden")
                    } else {
                        Button {
                            voiceRecorder.startRecording()
                        } label: {
                            Image(systemName: "mic.circle.fill")
                                .font(.system(size: 28))
                                .foregroundStyle(EywaTheme.pink)
                                .frame(width: 38, height: 38)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Sprachnachricht aufnehmen")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
        }
    }

    private var voiceRecordingBar: some View {
        HStack(alignment: .center, spacing: 10) {
            Button(role: .destructive) {
                voiceRecorder.cancelRecording()
            } label: {
                Image(systemName: "trash.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary)
                    .frame(width: 38, height: 38)
            }
            .buttonStyle(.plain)
            .help("Aufnahme abbrechen")

            HStack(spacing: 8) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 9, height: 9)
                Text(String(format: "%d:%02d", Int(voiceRecorder.elapsed) / 60, Int(voiceRecorder.elapsed) % 60))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                HStack(spacing: 2) {
                    ForEach(Array(voiceRecorder.waveformSamples.suffix(24).enumerated()), id: \.offset) { _, level in
                        Capsule()
                            .fill(EywaTheme.pink)
                            .frame(width: 3, height: max(4, CGFloat(level) * 20))
                    }
                }
                .frame(height: 22)
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            .background(EywaTheme.pinkSoft, in: Capsule())

            Button {
                if let result = voiceRecorder.finishRecording() {
                    onSendVoiceMessage(result.url, result.duration, result.waveform)
                }
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(EywaTheme.pink)
                    .frame(width: 38, height: 38)
            }
            .buttonStyle(.plain)
            .help("Sprachnachricht senden")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    #if os(macOS)
    private func attachmentPopoverRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(EywaTheme.pink)
                    .frame(width: 20)
                Text(title)
                    .foregroundStyle(.primary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    #endif

    private func composerContextBanner(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(EywaTheme.pink)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EywaTheme.pink)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                if case .editing = composerMode {
                    draftText = ""
                }
                composerMode = .normal
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.35))
    }

    private var isEditing: Bool {
        if case .editing = composerMode { return true }
        return false
    }

    private var canSend: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func markReadIfVisible() {
        #if os(macOS)
        guard NSApplication.shared.isActive else { return }
        #else
        guard scenePhase == .active else { return }
        #endif
        onMarkRead()
    }

    private func handlePickedPhotoItem(_ item: PhotosPickerItem) async {
        let supportedType = item.supportedContentTypes.first ?? .jpeg
        let ext = supportedType.preferredFilenameExtension ?? (supportedType.conforms(to: .movie) ? "mp4" : "jpg")
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("eywa-pick-\(UUID().uuidString).\(ext)")
        do {
            try data.write(to: tempURL)
            onSendFile(tempURL)
        } catch {
            // Ignore write errors
        }
    }

    private func sendCurrentMessage() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        switch composerMode {
        case .normal:
            onSendText(trimmed, nil)
        case .replying(let event):
            onSendText(trimmed, event.eventID)
        case .editing(let event):
            if let eventID = event.eventID {
                onEditText(eventID, trimmed)
            }
        }

        draftText = ""
        composerMode = .normal
        stopTyping()
    }

    private func handleTypingUpdate(text: String) {
        let isTyping = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isTyping && !lastTypingSent {
            lastTypingSent = true
            onTypingChanged(true)
        }
        typingResetTask?.cancel()
        if isTyping {
            typingResetTask = Task {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                stopTyping()
            }
        } else {
            stopTyping()
        }
    }

    private func stopTyping() {
        typingResetTask?.cancel()
        typingResetTask = nil
        if lastTypingSent {
            lastTypingSent = false
            onTypingChanged(false)
        }
    }

    private func insertMention(_ member: RoomMemberItem) {
        guard let atIndex = draftText.lastIndex(of: "@") else { return }
        draftText.replaceSubrange(atIndex..<draftText.endIndex, with: "\(member.userID) ")
    }

    private func shouldShowSenderHeader(at index: Int, event: TimelineEventItem) -> Bool {
        guard !event.isOwn else { return false }
        guard index > 0 else { return true }
        switch displayedEntries[index - 1].kind {
        case .event(let previous):
            return previous.senderID != event.senderID
        case .dateDivider, .readMarker:
            return true
        }
    }

    private func mediaKey(for content: TimelineContentKind) -> String? {
        switch content {
        case .image(let m), .video(let m), .audio(let m), .sticker(let m), .file(let m):
            return m.cacheKey
        default:
            return nil
        }
    }

    private static func formatDateDivider(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Heute" }
        if calendar.isDateInYesterday(date) { return "Gestern" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}
