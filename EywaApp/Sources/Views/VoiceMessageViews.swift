import SwiftUI

struct VoiceMessageBubbleView: View {
    let descriptor: MediaDescriptor
    let fileURL: URL?
    let isOwn: Bool
    let isLoading: Bool

    @State private var player = VoiceMessagePlayer()

    private var bars: [Float] {
        if !descriptor.waveform.isEmpty {
            let count = min(descriptor.waveform.count, 32)
            let step = max(1, descriptor.waveform.count / count)
            return stride(from: 0, to: descriptor.waveform.count, by: step).prefix(32).map {
                max(0.12, min(1.0, descriptor.waveform[$0]))
            }
        }
        return [0.25, 0.55, 0.8, 0.45, 0.9, 0.6, 0.35, 0.75, 0.95, 0.5, 0.4, 0.85, 0.65, 0.3, 0.7, 0.5, 0.4, 0.6, 0.35, 0.25]
    }

    private var progress: Double {
        let total = player.duration > 0 ? player.duration : Double(descriptor.durationMs ?? 0) / 1000.0
        guard total > 0 else { return 0 }
        return min(1, max(0, player.currentTime / total))
    }

    private var displayTime: String {
        if player.isPlaying || player.currentTime > 0 {
            return Self.formatSeconds(player.currentTime)
        }
        if player.duration > 0 {
            return Self.formatSeconds(player.duration)
        }
        if let ms = descriptor.durationMs {
            return Self.formatSeconds(Double(ms) / 1000.0)
        }
        return "0:00"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Button {
                    if let fileURL {
                        player.togglePlayback(fileURL: fileURL)
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(isOwn ? Color.white.opacity(0.22) : EywaTheme.pinkSoft)
                            .frame(width: 34, height: 34)
                        if isLoading && fileURL == nil {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.subheadline.bold())
                                .foregroundStyle(isOwn ? .white : EywaTheme.pink)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(fileURL == nil)

                VStack(alignment: .leading, spacing: 4) {
                    GeometryReader { geo in
                        HStack(alignment: .center, spacing: 2) {
                            ForEach(Array(bars.enumerated()), id: \.offset) { index, level in
                                let barProgress = Double(index) / Double(max(bars.count - 1, 1))
                                let isPlayed = barProgress <= progress && (player.isPlaying || player.currentTime > 0)
                                Capsule()
                                    .fill(barColor(isPlayed: isPlayed))
                                    .frame(height: max(4, CGFloat(level) * geo.size.height))
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            let fraction = location.x / max(geo.size.width, 1)
                            player.seek(to: fraction)
                        }
                    }
                    .frame(height: 22)

                    HStack {
                        Text(displayTime)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(isOwn ? .white.opacity(0.8) : .secondary)
                        Spacer()
                        if descriptor.isVoice {
                            Image(systemName: "mic.fill")
                                .font(.caption2)
                                .foregroundStyle(isOwn ? .white.opacity(0.7) : .secondary)
                        }
                    }
                }
            }
            .frame(minWidth: 210, maxWidth: 260)

            if let error = player.errorMessage {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(isOwn ? .yellow : .red)
            }
        }
        .onDisappear {
            player.stop()
        }
    }

    private func barColor(isPlayed: Bool) -> Color {
        if isOwn {
            return isPlayed ? .white : .white.opacity(0.45)
        } else {
            return isPlayed ? EywaTheme.pink : Color.primary.opacity(0.22)
        }
    }

    private static func formatSeconds(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
