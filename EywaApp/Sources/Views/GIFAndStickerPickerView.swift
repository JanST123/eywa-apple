import SwiftUI

struct EywaStickerItem: Identifiable, Sendable, Hashable {
    let id: String
    let emoji: String
    let label: String
    let accentHex: UInt32

    static let defaultPack: [EywaStickerItem] = [
        .init(id: "hi", emoji: "👋", label: "Hallo!", accentHex: 0xFF2E93),
        .init(id: "yay", emoji: "🎉", label: "Juhu!", accentHex: 0xFF8A00),
        .init(id: "love", emoji: "💖", label: "Hab dich lieb", accentHex: 0xFF2E93),
        .init(id: "lol", emoji: "😂", label: "Haha!", accentHex: 0xFFD000),
        .init(id: "cool", emoji: "😎", label: "Cool!", accentHex: 0x00A8E8),
        .init(id: "ok", emoji: "👍", label: "Alles klar!", accentHex: 0x22C55E),
        .init(id: "food", emoji: "🍕", label: "Hunger!", accentHex: 0xF97316),
        .init(id: "sleep", emoji: "😴", label: "Gute Nacht", accentHex: 0x6366F1),
        .init(id: "star", emoji: "⭐️", label: "Super!", accentHex: 0xEAB308),
        .init(id: "cat", emoji: "🐱", label: "Miau!", accentHex: 0xEC4899),
        .init(id: "dog", emoji: "🐶", label: "Wuff!", accentHex: 0xA855F7),
        .init(id: "rocket", emoji: "🚀", label: "Los geht's!", accentHex: 0x3B82F6),
    ]

    var color: Color {
        let r = Double((accentHex >> 16) & 0xFF) / 255.0
        let g = Double((accentHex >> 8) & 0xFF) / 255.0
        let b = Double(accentHex & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    /// Renders this sticker as a crisp 512x512 PNG suitable for Matrix `m.sticker` / `m.image`.
    @MainActor
    func renderPNGData() -> Data? {
        let view = ZStack {
            RoundedRectangle(cornerRadius: 56, style: .continuous)
                .fill(color.opacity(0.18))
                .overlay(
                    RoundedRectangle(cornerRadius: 56, style: .continuous)
                        .strokeBorder(EywaTheme.ink, lineWidth: 10)
                )
            VStack(spacing: 12) {
                Text(emoji)
                    .font(.system(size: 180))
                Text(label)
                    .font(.system(size: 42, weight: .black, design: .rounded))
                    .foregroundStyle(EywaTheme.ink)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
                    .background(.white, in: Capsule())
                    .overlay(Capsule().strokeBorder(EywaTheme.ink, lineWidth: 5))
            }
            .padding(24)
        }
        .frame(width: 512, height: 512)

        let renderer = ImageRenderer(content: view)
        renderer.scale = 1.0
        #if os(macOS)
        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff)
        else { return nil }
        return rep.representation(using: .png, properties: [:])
        #else
        return renderer.uiImage?.pngData()
        #endif
    }
}

struct GIFAndStickerPickerView: View {
    let onSelectGIF: (GIFSearchResult) -> Void
    let onSelectSticker: (EywaStickerItem) -> Void
    let onOpenSettings: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab: PickerTab = .stickers
    @State private var searchQuery: String = ""
    @State private var gifResults: [GIFSearchResult] = []
    @State private var isLoadingGIFs: Bool = false
    @State private var gifError: String?
    @State private var searchTask: Task<Void, Never>?

    private let gifService = GIFSearchService()

    enum PickerTab: String, CaseIterable, Identifiable {
        case stickers = "Sticker"
        case gifs = "GIFs"
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Typ", selection: $selectedTab) {
                    ForEach(PickerTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                Divider()

                switch selectedTab {
                case .stickers:
                    stickerGrid
                case .gifs:
                    gifBrowser
                }
            }
            .navigationTitle("Sticker & GIFs")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
        .onChange(of: selectedTab) { _, tab in
            if tab == .gifs && gifResults.isEmpty {
                triggerGIFSearch()
            }
        }
    }

    private var stickerGrid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 12)], spacing: 12) {
                ForEach(EywaStickerItem.defaultPack) { sticker in
                    Button {
                        onSelectSticker(sticker)
                        dismiss()
                    } label: {
                        VStack(spacing: 6) {
                            Text(sticker.emoji)
                                .font(.system(size: 46))
                            Text(sticker.label)
                                .font(.caption.bold())
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(sticker.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(sticker.color.opacity(0.35), lineWidth: 1.5)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
    }

    private var gifBrowser: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("GIFs suchen (kinderfreundlich)…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .onSubmit { triggerGIFSearch() }
                    .onChange(of: searchQuery) { _, _ in
                        triggerGIFSearch(debounced: true)
                    }
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(12)

            if isLoadingGIFs && gifResults.isEmpty {
                Spacer()
                ProgressView("Suche GIFs…")
                Spacer()
            } else if let gifError {
                Spacer()
                ContentUnavailableView {
                    Label("GIF-Suche nicht eingerichtet", systemImage: "sparkles.tv")
                } description: {
                    Text(gifError)
                } actions: {
                    Button("Einstellungen öffnen") {
                        dismiss()
                        onOpenSettings()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(EywaTheme.pink)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                        ForEach(gifResults) { item in
                            Button {
                                onSelectGIF(item)
                                dismiss()
                            } label: {
                                GIFPreviewTile(url: item.previewURL)
                                    .frame(height: 110)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 16)
                }
            }
        }
    }

    private func triggerGIFSearch(debounced: Bool = false) {
        searchTask?.cancel()
        searchTask = Task {
            if debounced {
                try? await Task.sleep(for: .milliseconds(350))
            }
            guard !Task.isCancelled else { return }
            isLoadingGIFs = true
            gifError = nil
            defer { isLoadingGIFs = false }
            do {
                gifResults = try await gifService.search(query: searchQuery)
            } catch {
                if !Task.isCancelled {
                    gifResults = []
                    gifError = error.localizedDescription
                }
            }
        }
    }
}

private struct GIFPreviewTile: View {
    let url: URL
    @State private var data: Data?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.quaternary.opacity(0.4))
            if let data {
                AnimatedOrStaticImage(data: data)
                    .scaledToFill()
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .task(id: url) {
            if let (loaded, _) = try? await URLSession.shared.data(from: url) {
                data = loaded
            }
        }
    }
}
