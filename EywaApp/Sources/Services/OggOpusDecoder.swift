import AVFoundation
import Foundation

/// Pure-Swift Ogg/Opus container demuxer + Apple AudioToolbox (`kAudioFormatOpus`) decoder.
/// Decodes `audio/ogg` (Opus) voice notes (e.g. from `mautrix-whatsapp` & Matrix) into a
/// playable temporary WAV file on both macOS and iOS with zero external dependencies.
enum OggOpusDecoder {
    enum DecoderError: LocalizedError {
        case notOggOpus
        case converterCreationFailed
        case conversionFailed

        var errorDescription: String? {
            switch self {
            case .notOggOpus: return "Kein gültiges Ogg/Opus-Audio."
            case .converterCreationFailed: return "Opus-Decoder konnte nicht initialisiert werden."
            case .conversionFailed: return "Ogg/Opus-Audiodatei konnte nicht dekodiert werden."
            }
        }
    }

    static func isOggData(_ data: Data) -> Bool {
        data.count >= 4 && data[0] == 0x4F && data[1] == 0x67 && data[2] == 0x67 && data[3] == 0x53 // "OggS"
    }

    /// Decodes an Ogg/Opus file to a PCM WAV file at `outputURL`.
    static func decodeToWAV(inputURL: URL, outputURL: URL) throws {
        let data = try Data(contentsOf: inputURL)
        let (channels, preSkip, packets) = try extractOpusPackets(from: data)
        guard !packets.isEmpty else { throw DecoderError.notOggOpus }

        let channelCount = max(1, min(Int(channels), 2))
        let sampleRate: Double = 48_000

        var inDesc = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatOpus,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 960,
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(channelCount),
            mBitsPerChannel: 0,
            mReserved: 0
        )

        guard let inputFormat = AVAudioFormat(streamDescription: &inDesc),
              let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: AVAudioChannelCount(channelCount),
                interleaved: false
              ),
              let converter = AVAudioConverter(from: inputFormat, to: outputFormat)
        else {
            throw DecoderError.converterCreationFailed
        }

        var decodedSamples: [[Float]] = Array(repeating: [], count: channelCount)
        let maxFramesPerPacket: AVAudioFrameCount = 5760 // 120ms @ 48kHz max Opus packet

        for packet in packets {
            guard !packet.isEmpty else { continue }
            let compressed = AVAudioCompressedBuffer(
                format: inputFormat,
                packetCapacity: 1,
                maximumPacketSize: packet.count
            )
            packet.withUnsafeBytes { rawBuf in
                if let base = rawBuf.baseAddress {
                    memcpy(compressed.data, base, packet.count)
                }
            }
            compressed.byteLength = UInt32(packet.count)
            compressed.packetCount = 1
            compressed.packetDescriptions?.pointee = AudioStreamPacketDescription(
                mStartOffset: 0,
                mVariableFramesInPacket: 0,
                mDataByteSize: UInt32(packet.count)
            )

            guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: maxFramesPerPacket) else {
                continue
            }

            var provided = false
            var convError: NSError?
            let status = converter.convert(to: pcmBuffer, error: &convError) { _, outStatus in
                if provided {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                provided = true
                outStatus.pointee = .haveData
                return compressed
            }

            if status == .error { continue }
            let frameCount = Int(pcmBuffer.frameLength)
            if frameCount > 0, let floatData = pcmBuffer.floatChannelData {
                for ch in 0..<channelCount {
                    let ptr = floatData[ch]
                    decodedSamples[ch].append(contentsOf: UnsafeBufferPointer(start: ptr, count: frameCount))
                }
            }
        }

        let skip = min(Int(preSkip), decodedSamples[0].count)
        let totalFrames = decodedSamples[0].count - skip
        guard totalFrames > 0 else { throw DecoderError.conversionFailed }

        let outFile = try AVAudioFile(
            forWriting: outputURL,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channelCount,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ]
        )

        guard let writeBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(totalFrames)),
              let outFloat = writeBuffer.floatChannelData
        else {
            throw DecoderError.conversionFailed
        }
        writeBuffer.frameLength = AVAudioFrameCount(totalFrames)
        for ch in 0..<channelCount {
            decodedSamples[ch].withUnsafeBufferPointer { src in
                if let base = src.baseAddress {
                    memcpy(outFloat[ch], base.advanced(by: skip), totalFrames * MemoryLayout<Float>.size)
                }
            }
        }
        try outFile.write(from: writeBuffer)
    }

    private static func extractOpusPackets(from data: Data) throws -> (channels: UInt8, preSkip: UInt16, packets: [Data]) {
        guard isOggData(data) else { throw DecoderError.notOggOpus }

        var offset = 0
        var channels: UInt8 = 1
        var preSkip: UInt16 = 0
        var packets: [Data] = []
        var currentPacket = Data()
        var foundOpusHead = false

        let bytes = [UInt8](data)
        let count = bytes.count

        while offset + 27 <= count {
            guard bytes[offset] == 0x4F,
                  bytes[offset + 1] == 0x67,
                  bytes[offset + 2] == 0x67,
                  bytes[offset + 3] == 0x53
            else {
                offset += 1
                continue
            }

            let numSegments = Int(bytes[offset + 26])
            let headerEnd = offset + 27 + numSegments
            guard headerEnd <= count else { break }

            let segmentTable = bytes[(offset + 27)..<headerEnd]
            var dataCursor = headerEnd

            for segLenU8 in segmentTable {
                let segLen = Int(segLenU8)
                guard dataCursor + segLen <= count else { break }
                if segLen > 0 {
                    currentPacket.append(contentsOf: bytes[dataCursor..<(dataCursor + segLen)])
                }
                dataCursor += segLen

                if segLen < 255 {
                    if !currentPacket.isEmpty {
                        if currentPacket.count >= 19,
                           String(data: currentPacket.prefix(8), encoding: .ascii) == "OpusHead"
                        {
                            foundOpusHead = true
                            channels = currentPacket[9]
                            preSkip = UInt16(currentPacket[10]) | (UInt16(currentPacket[11]) << 8)
                        } else if currentPacket.count >= 8,
                                  String(data: currentPacket.prefix(8), encoding: .ascii) == "OpusTags"
                        {
                            // Skip comment header
                        } else if foundOpusHead {
                            packets.append(currentPacket)
                        }
                        currentPacket.removeAll(keepingCapacity: true)
                    }
                }
            }

            offset = dataCursor
        }

        guard foundOpusHead else { throw DecoderError.notOggOpus }
        return (channels, preSkip, packets)
    }
}
