import AVKit
import ImageIO
import SwiftUI

struct MediaPresentationItem: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let fileURL: URL
    let isVideo: Bool
    let isGIF: Bool
}

/// Renders an inline image (including animated GIF / animated WebP via CGImageSource).
struct InlineImageView: View {
    let data: Data?
    let descriptor: MediaDescriptor
    let maxWidth: CGFloat
    let maxHeight: CGFloat
    let isLoading: Bool
    let onTap: () -> Void

    private var aspectRatio: CGFloat? {
        guard let w = descriptor.width, let h = descriptor.height, w > 0, h > 0 else {
            return nil
        }
        return CGFloat(w) / CGFloat(h)
    }

    var body: some View {
        Button(action: onTap) {
            ZStack {
                if let data {
                    AnimatedOrStaticImage(data: data)
                        .aspectRatio(contentMode: .fit)
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.quaternary.opacity(0.4))
                        .frame(
                            width: min(maxWidth, 240),
                            height: aspectRatio.map { min(maxHeight, min(maxWidth, 240) / $0) } ?? 160
                        )
                        .overlay {
                            if isLoading {
                                ProgressView()
                            } else {
                                Image(systemName: "photo")
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                }
            }
            .frame(maxWidth: maxWidth, maxHeight: maxHeight)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Displays animated GIF/WebP frames when multiple frames exist, or a static image otherwise.
struct AnimatedOrStaticImage: View {
    let data: Data

    @State private var frames: [(image: PlatformImage, duration: TimeInterval)] = []
    @State private var currentFrameIndex: Int = 0
    @State private var staticImage: PlatformImage?

    var body: some View {
        Group {
            if !frames.isEmpty {
                Image(platformImage: frames[currentFrameIndex % frames.count].image)
                    .resizable()
                    .scaledToFit()
            } else if let staticImage {
                Image(platformImage: staticImage)
                    .resizable()
                    .scaledToFit()
            } else {
                Color.clear.frame(width: 120, height: 120)
            }
        }
        .task(id: data) {
            let decoded = Self.decodeFrames(from: data)
            if decoded.count > 1 {
                frames = decoded
                staticImage = nil
                currentFrameIndex = 0
                while !Task.isCancelled {
                    let delay = max(decoded[currentFrameIndex % decoded.count].duration, 0.04)
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    if Task.isCancelled { break }
                    currentFrameIndex = (currentFrameIndex + 1) % decoded.count
                }
            } else {
                frames = []
                staticImage = decoded.first?.image ?? PlatformImage(data: data)
            }
        }
    }

    private static func decodeFrames(from data: Data) -> [(image: PlatformImage, duration: TimeInterval)] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return []
        }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else {
            if let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                return [(image: platformImage(from: cg), duration: 0.1)]
            }
            return []
        }
        let cappedCount = min(count, 180)
        var result: [(image: PlatformImage, duration: TimeInterval)] = []
        result.reserveCapacity(cappedCount)
        for index in 0..<cappedCount {
            guard let cg = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            let duration = frameDuration(source: source, index: index)
            result.append((image: platformImage(from: cg), duration: duration))
        }
        return result
    }

    private static func platformImage(from cgImage: CGImage) -> PlatformImage {
        #if os(macOS)
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        #else
        return UIImage(cgImage: cgImage)
        #endif
    }

    private static func frameDuration(source: CGImageSource, index: Int) -> TimeInterval {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return 0.1
        }
        if let gifDict = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            if let unclamped = gifDict[kCGImagePropertyGIFUnclampedDelayTime] as? Double, unclamped > 0 {
                return unclamped
            }
            if let delay = gifDict[kCGImagePropertyGIFDelayTime] as? Double, delay > 0 {
                return delay
            }
        }
        if let webpDict = props[kCGImagePropertyWebPDictionary] as? [CFString: Any] {
            if let unclamped = webpDict[kCGImagePropertyWebPUnclampedDelayTime] as? Double, unclamped > 0 {
                return unclamped
            }
            if let delay = webpDict[kCGImagePropertyWebPDelayTime] as? Double, delay > 0 {
                return delay
            }
        }
        return 0.1
    }
}

/// Inline video player:
/// - For `isGIF == true` (e.g. WhatsApp MP4 GIFs with `fi.mau.gif`): plays muted in a continuous loop inline.
/// - For normal videos: renders inline `VideoPlayer` plus a fullscreen expand button.
struct InlineVideoView: View {
    let fileURL: URL?
    let descriptor: MediaDescriptor
    let maxWidth: CGFloat
    let maxHeight: CGFloat
    let isLoading: Bool
    let onOpenFullscreen: () -> Void

    @State private var queuePlayer: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var standardPlayer: AVPlayer?

    private var size: CGSize {
        let ratio: CGFloat
        if let w = descriptor.width, let h = descriptor.height, w > 0, h > 0 {
            ratio = CGFloat(w) / CGFloat(h)
        } else {
            ratio = 16.0 / 9.0
        }
        var width = maxWidth
        var height = width / ratio
        if height > maxHeight {
            height = maxHeight
            width = height * ratio
        }
        return CGSize(width: max(width, 160), height: max(height, 110))
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if fileURL != nil {
                if descriptor.isGIF {
                    Group {
                        if let queuePlayer {
                            LoopingVideoLayerView(player: queuePlayer)
                                .frame(width: size.width, height: size.height)
                                .onTapGesture(perform: onOpenFullscreen)
                        } else {
                            Color.black.opacity(0.1)
                                .frame(width: size.width, height: size.height)
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        Text("GIF")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.6), in: Capsule())
                            .foregroundStyle(.white)
                            .padding(8)
                    }
                } else {
                    Group {
                        if let standardPlayer {
                            VideoPlayer(player: standardPlayer)
                                .frame(width: size.width, height: size.height)
                        } else {
                            Color.black.opacity(0.1)
                                .frame(width: size.width, height: size.height)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        Button(action: onOpenFullscreen) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.bold())
                                .padding(7)
                                .background(.black.opacity(0.55), in: Circle())
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .padding(8)
                        .help("Vollbild")
                    }
                }
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.quaternary.opacity(0.4))
                    .frame(width: size.width, height: size.height)
                    .overlay {
                        if isLoading {
                            ProgressView()
                        } else {
                            VStack(spacing: 6) {
                                Image(systemName: descriptor.isGIF ? "sparkles.tv" : "play.circle.fill")
                                    .font(.largeTitle)
                                    .foregroundStyle(.secondary)
                                Text(descriptor.isGIF ? "GIF wird geladen…" : "Video wird geladen…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .task(id: fileURL) {
            cleanupPlayers()
            guard let fileURL else { return }
            if descriptor.isGIF {
                let item = AVPlayerItem(url: fileURL)
                let player = AVQueuePlayer()
                player.isMuted = true
                let playerLooper = AVPlayerLooper(player: player, templateItem: item)
                queuePlayer = player
                looper = playerLooper
                player.play()
            } else {
                standardPlayer = AVPlayer(url: fileURL)
            }
        }
        .onDisappear {
            cleanupPlayers()
        }
    }

    private func cleanupPlayers() {
        queuePlayer?.pause()
        queuePlayer = nil
        looper = nil
        standardPlayer?.pause()
        standardPlayer = nil
    }
}

#if os(macOS)
private struct LoopingVideoLayerView: NSViewRepresentable {
    let player: AVQueuePlayer

    func makeNSView(context: Context) -> PlayerLayerNSView {
        let view = PlayerLayerNSView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateNSView(_ nsView: PlayerLayerNSView, context: Context) {
        if nsView.playerLayer.player !== player {
            nsView.playerLayer.player = player
        }
    }

    final class PlayerLayerNSView: NSView {
        let playerLayer = AVPlayerLayer()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.addSublayer(playerLayer)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func layout() {
            super.layout()
            playerLayer.frame = bounds
        }
    }
}
#else
private struct LoopingVideoLayerView: UIViewRepresentable {
    let player: AVQueuePlayer

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PlayerLayerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    final class PlayerLayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
#endif

struct FullscreenMediaView: View {
    let item: MediaPresentationItem
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var imageData: Data?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if item.isVideo {
                    if let player {
                        VideoPlayer(player: player)
                            .ignoresSafeArea(edges: .bottom)
                    } else {
                        ProgressView()
                            .tint(.white)
                    }
                } else if let imageData {
                    AnimatedOrStaticImage(data: imageData)
                        .padding()
                } else {
                    ProgressView()
                        .tint(.white)
                }
            }
            .navigationTitle(item.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: item.fileURL) {
                        Label("Teilen", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 640, minHeight: 480)
        #endif
        .task {
            if item.isVideo {
                let avPlayer = AVPlayer(url: item.fileURL)
                avPlayer.isMuted = item.isGIF
                player = avPlayer
                avPlayer.play()
            } else {
                imageData = try? Data(contentsOf: item.fileURL)
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }
}
