import AVFoundation
import Foundation
import TTSCore
#if canImport(LAME)
import LAME
#endif

/// Converts a lossless generation (.caf, float32) into the user's export format (spec §6).
/// Streams in one-second blocks, so even hours of audio use little memory.
enum AudioExporter {
    /// Formats this build can write. MP3 needs the LAME library (in the full app; not in the Playgrounds copy).
    static var supportedFormats: [ExportFormat] {
        #if canImport(LAME)
        return ExportFormat.allCases
        #else
        return ExportFormat.allCases.filter { $0 != .mp3 }
        #endif
    }

    /// The default, or AAC where MP3 isn't available.
    static func usable(_ format: ExportFormat) -> ExportFormat {
        supportedFormats.contains(format) ? format : .aac192
    }

    static func export(_ source: URL, as format: ExportFormat, named baseName: String) async throws -> URL {
        let safeName = baseName.components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted)
            .joined().trimmingCharacters(in: .whitespaces)
        let name = (safeName.isEmpty ? "Speech" : String(safeName.prefix(40))) + "." + usable(format).fileExtension
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Exports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let destination = dir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: destination)

        let format = usable(format)
        try await Task.detached(priority: .userInitiated) {
            let input = try AVAudioFile(forReading: source)
            let sampleRate = input.processingFormat.sampleRate
            #if canImport(LAME)
            if format == .mp3 {
                try MP3Encoder.encode(input, to: destination)
                return
            }
            #endif
            let settings: [String: Any]
            switch format {
            case .mp3:
                throw CocoaError(.featureUnsupported)
            case .aac192:
                settings = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: sampleRate,
                    AVNumberOfChannelsKey: 1,
                    // AAC allows at most ~6 bits per sample per channel: 144 kbps at 24 kHz, 192 kbps at 44.1/48 kHz.
                    AVEncoderBitRateKey: ExportFormat.aacBitRate(sampleRate: Int(sampleRate)),
                ]
            case .alac:
                settings = [
                    AVFormatIDKey: kAudioFormatAppleLossless,
                    AVSampleRateKey: sampleRate,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderBitDepthHintKey: 16,
                ]
            case .wav:
                settings = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: sampleRate,
                    AVNumberOfChannelsKey: 1,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                ]
            }
            let output: AVAudioFile
            do {
                output = try AVAudioFile(forWriting: destination, settings: settings,
                                         commonFormat: .pcmFormatFloat32, interleaved: false)
            } catch where format == .aac192 {
                // Some devices refuse the max AAC rate at 24 kHz; 128 kbps is the spec's floor and always works.
                var fallback = settings
                fallback[AVEncoderBitRateKey] = 128_000
                output = try AVAudioFile(forWriting: destination, settings: fallback,
                                         commonFormat: .pcmFormatFloat32, interleaved: false)
            }
            let block = AVAudioFrameCount(sampleRate)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: block) else {
                throw CocoaError(.fileWriteUnknown)
            }
            while input.framePosition < input.length {
                try Task.checkCancellation()
                try input.read(into: buffer, frameCount: block)
                if buffer.frameLength == 0 { break }
                try output.write(from: buffer)
            }
        }.value
        return destination
    }

    /// Size estimate shown before exporting.
    static func estimatedSize(durationSeconds: Double, sampleRate: Int, format: ExportFormat) -> Int64 {
        Int64(durationSeconds * Double(format.estimatedBytesPerSecond(sampleRate: sampleRate)))
    }
}

#if canImport(LAME)
/// Constant-bit-rate mono MP3 with LAME (LGPL, linked as a separate dynamic framework). Streams in blocks.
enum MP3Encoder {
    enum Failure: LocalizedError {
        case setup
        case encode(Int32)
        var errorDescription: String? { "The MP3 couldn't be made. Try another format." }
    }

    static func encode(_ input: AVAudioFile, to destination: URL) throws {
        guard let lame = lame_init() else { throw Failure.setup }
        defer { lame_close(lame) }
        let rate = Int32(input.processingFormat.sampleRate)
        lame_set_in_samplerate(lame, rate)
        lame_set_out_samplerate(lame, rate)
        lame_set_num_channels(lame, 1)
        lame_set_mode(lame, MONO)
        lame_set_VBR(lame, vbr_off)
        lame_set_brate(lame, Int32(ExportFormat.mp3BitRate(sampleRate: Int(rate)) / 1000))
        lame_set_quality(lame, 2) // 0 best ... 9 fastest; 2 is LAME's recommended high quality
        guard lame_init_params(lame) >= 0 else { throw Failure.setup }

        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        let block: AVAudioFrameCount = 16_384
        guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: block) else {
            throw Failure.setup
        }
        let capacity = Int(block) * 5 / 4 + 7_200 // LAME's worst case for one block
        var out = [UInt8](repeating: 0, count: capacity)
        while input.framePosition < input.length {
            try Task.checkCancellation()
            try input.read(into: buffer, frameCount: block)
            let frames = Int32(buffer.frameLength)
            if frames == 0 { break }
            let samples = buffer.floatChannelData![0]
            let written = out.withUnsafeMutableBufferPointer { dst in
                lame_encode_buffer_ieee_float(lame, samples, samples, frames, dst.baseAddress, Int32(capacity))
            }
            guard written >= 0 else { throw Failure.encode(written) }
            if written > 0 { try handle.write(contentsOf: out[0..<Int(written)]) }
        }
        let tail = out.withUnsafeMutableBufferPointer { dst in
            lame_encode_flush(lame, dst.baseAddress, Int32(capacity))
        }
        if tail > 0 { try handle.write(contentsOf: out[0..<Int(tail)]) }
    }
}
#endif
