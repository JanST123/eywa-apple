import AVFoundation
import Foundation
import Observation

/// Manages audio playback (including Ogg/Opus via `OggOpusDecoder`) and voice message recording.
@Observable
final class VoiceMessagePlayer: NSObject, AVAudioPlayerDelegate {
    var isPlaying: Bool = false
    var currentTime: TimeInterval = 0
    var duration: TimeInterval = 0
    var errorMessage: String?

    private var player: AVAudioPlayer?
    private var progressTimer: Task<Void, Never>?
    private var loadedSourceURL: URL?

    func togglePlayback(fileURL: URL) {
        if isPlaying {
            pause()
            return
        }

        if loadedSourceURL != fileURL || player == nil {
            preparePlayer(for: fileURL)
        }

        guard let player else { return }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        player.play()
        isPlaying = true
        startProgressTimer()
    }

    func pause() {
        player?.pause()
        isPlaying = false
        progressTimer?.cancel()
        progressTimer = nil
    }

    func stop() {
        player?.stop()
        player = nil
        loadedSourceURL = nil
        isPlaying = false
        currentTime = 0
        progressTimer?.cancel()
        progressTimer = nil
    }

    func seek(to fraction: Double) {
        guard let player, duration > 0 else { return }
        let clamped = max(0, min(1, fraction))
        player.currentTime = duration * clamped
        currentTime = player.currentTime
    }

    private func preparePlayer(for sourceURL: URL) {
        errorMessage = nil
        var playableURL = sourceURL

        if let header = try? Data(contentsOf: sourceURL, options: .mappedIfSafe),
           OggOpusDecoder.isOggData(header)
        {
            let wavURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("eywa-opus-\(sourceURL.lastPathComponent).wav")
            if !FileManager.default.fileExists(atPath: wavURL.path) {
                do {
                    try OggOpusDecoder.decodeToWAV(inputURL: sourceURL, outputURL: wavURL)
                } catch {
                    errorMessage = error.localizedDescription
                    return
                }
            }
            playableURL = wavURL
        }

        do {
            let avPlayer = try AVAudioPlayer(contentsOf: playableURL)
            avPlayer.delegate = self
            avPlayer.prepareToPlay()
            self.player = avPlayer
            self.duration = avPlayer.duration
            self.currentTime = 0
            self.loadedSourceURL = sourceURL
        } catch {
            errorMessage = "Audio konnte nicht abgespielt werden: \(error.localizedDescription)"
        }
    }

    private func startProgressTimer() {
        progressTimer?.cancel()
        progressTimer = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, let player = self.player else { break }
                self.currentTime = player.currentTime
                self.duration = player.duration
                if !player.isPlaying {
                    self.isPlaying = false
                    break
                }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.isPlaying = false
            self?.currentTime = 0
            self?.progressTimer?.cancel()
        }
    }
}

@Observable
final class VoiceMessageRecorder {
    var isRecording: Bool = false
    var elapsed: TimeInterval = 0
    var waveformSamples: [Float] = []
    var errorMessage: String?

    private var recorder: AVAudioRecorder?
    private var outputURL: URL?
    private var meterTimer: Task<Void, Never>?
    private var startDate: Date?

    func startRecording() {
        errorMessage = nil
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("eywa-voice-\(UUID().uuidString).m4a")

        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
        } catch {
            errorMessage = "Mikrofon-Session fehlgeschlagen: \(error.localizedDescription)"
            return
        }
        #endif

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]

        do {
            let rec = try AVAudioRecorder(url: url, settings: settings)
            rec.isMeteringEnabled = true
            rec.prepareToRecord()
            guard rec.record() else {
                errorMessage = "Aufnahme konnte nicht gestartet werden (Mikrofonberechtigung prüfen)."
                return
            }
            self.recorder = rec
            self.outputURL = url
            self.waveformSamples = []
            self.elapsed = 0
            self.startDate = Date()
            self.isRecording = true

            meterTimer = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    guard let self, let rec = self.recorder, rec.isRecording else { break }
                    rec.updateMeters()
                    let db = rec.averagePower(forChannel: 0)
                    let normalized = max(0.05, min(1.0, (db + 50.0) / 50.0))
                    self.waveformSamples.append(normalized)
                    if let start = self.startDate {
                        self.elapsed = Date().timeIntervalSince(start)
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        } catch {
            errorMessage = "Aufnahme fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    func cancelRecording() {
        meterTimer?.cancel()
        meterTimer = nil
        recorder?.stop()
        recorder = nil
        if let url = outputURL {
            try? FileManager.default.removeItem(at: url)
        }
        outputURL = nil
        isRecording = false
        elapsed = 0
        waveformSamples = []
    }

    func finishRecording() -> (url: URL, duration: TimeInterval, waveform: [Float])? {
        meterTimer?.cancel()
        meterTimer = nil
        let finalDuration = max(elapsed, 0.3)
        recorder?.stop()
        recorder = nil
        isRecording = false

        guard let url = outputURL else { return nil }
        outputURL = nil

        let downsampled = Self.resampleWaveform(waveformSamples, targetCount: 40)
        elapsed = 0
        waveformSamples = []
        return (url, finalDuration, downsampled)
    }

    private static func resampleWaveform(_ samples: [Float], targetCount: Int) -> [Float] {
        guard !samples.isEmpty else { return Array(repeating: 0.25, count: targetCount) }
        if samples.count <= targetCount { return samples }
        let stride = Double(samples.count) / Double(targetCount)
        return (0..<targetCount).map { idx in
            let start = Int(Double(idx) * stride)
            let end = min(samples.count, max(start + 1, Int(Double(idx + 1) * stride)))
            let slice = samples[start..<end]
            return slice.reduce(0, +) / Float(slice.count)
        }
    }
}
