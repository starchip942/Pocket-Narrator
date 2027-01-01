import AVFoundation
import Foundation
import TTSCore
#if canImport(LAME)
import LAME
#endif

/// Converts a lossless generation (.caf) into the user's export format (spec §6).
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

    private static var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("Exports", isDirectory: true) }

    /// Removes the copies made for sharing, once the app they were shared with has had time to take them.
    static func removeOldSoon() {
        // Listed now, so an export begun meanwhile isn't touched.
        let old = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(120))
            for url in old { try? FileManager.default.removeItem(at: url) }
        }
    }

    enum Failure: LocalizedError {
        case tooLongForWAV
        var errorDescription: String? { "This recording is too long for a WAV file, which can't be larger than 4 GB. Choose Apple Lossless: it sounds the same and the file is smaller." }
    }

    static func export(_ source: URL, as format: ExportFormat, sampleRate rate: ExportSampleRate, named baseName: String) async throws -> URL {
        let safeName = baseName.components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted)
            .joined().trimmingCharacters(in: .whitespaces)
        let name = (safeName.isEmpty ? "Speech" : String(safeName.prefix(40))) + "." + usable(format).fileExtension
        // A folder of its own, so an export that was just cancelled can't touch this one's file.
        let dir = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let destination = dir.appendingPathComponent(name)

        let format = usable(format)
        let work = Task<Void, Error>.detached(priority: .userInitiated) {
            let input = try ExportReader(source, sampleRate: Double(rate.rawValue))
            let sampleRate = input.format.sampleRate
            // A WAV file's sizes are 32-bit numbers: a longer one would come out broken.
            if format == .wav, input.seconds * sampleRate * 2 > 4_200_000_000 { throw Failure.tooLongForWAV }
            #if canImport(LAME)
            if format == .mp3 {
                try MP3Encoder.encode(input, to: destination)
                return
            }
            #endif
            var settings: [String: Any]
            switch format {
            case .mp3:
                throw CocoaError(.featureUnsupported)
            case .aac192:
                settings = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: sampleRate,
                    AVNumberOfChannelsKey: 1,
                ]
                // Without one, the encoder picks its own.
                if let rate = aacBitRate(sampleRate: sampleRate) { settings[AVEncoderBitRateKey] = rate }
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
            let output = try AVAudioFile(forWriting: destination, settings: settings,
                                         commonFormat: .pcmFormatFloat32, interleaved: false)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: input.format, frameCapacity: AVAudioFrameCount(sampleRate)) else {
                throw CocoaError(.fileWriteUnknown)
            }
            while try input.read(into: buffer) {
                try Task.checkCancellation()
                try output.write(from: buffer)
            }
        }
        do {
            try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        } catch {
            try? FileManager.default.removeItem(at: dir) // no half files
            throw error
        }
        return destination
    }

    /// The highest mono AAC bit rate this device's encoder takes at this sample rate, up to 192 kbps. Asking for more
    /// makes the export fail, and the limit at 24 kHz is well below the one at 44.1 and 48 kHz.
    private static func aacBitRate(sampleRate: Double) -> Int? {
        guard let pcm = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let aac = AVAudioFormat(settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1]),
              let rates = AVAudioConverter(from: pcm, to: aac)?.applicableEncodeBitRates else { return nil }
        let wanted = ExportFormat.aacBitRate(sampleRate: Int(sampleRate))
        return rates.map(\.intValue).filter { $0 > 0 && $0 <= wanted }.max()
    }

    /// Size estimate shown before exporting.
    static func estimatedSize(durationSeconds: Double, sampleRate: Int, format: ExportFormat) -> Int64 {
        if format == .aac192, let rate = aacBitRate(sampleRate: Double(sampleRate)) { return Int64(durationSeconds * Double(rate) / 8) }
        return Int64(durationSeconds * Double(format.estimatedBytesPerSecond(sampleRate: sampleRate)))
    }
}

/// Reads a recording block by block at the sample rate of the export.
private final class ExportReader {
    let format: AVAudioFormat
    private let file: AVAudioFile
    /// Nil when the recording already has that rate.
    private let converter: AVAudioConverter?
    private let source: AVAudioPCMBuffer
    var seconds: Double { Double(file.length) / file.processingFormat.sampleRate }

    init(_ url: URL, sampleRate: Double) throws {
        file = try AVAudioFile(forReading: url)
        let input = file.processingFormat
        guard let source = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(input.sampleRate)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.source = source
        if input.sampleRate == sampleRate {
            format = input
            converter = nil
        } else {
            guard let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
                  let converter = AVAudioConverter(from: input, to: output) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            format = output
            self.converter = converter
        }
    }

    /// Fills the buffer with the next block. False at the end.
    func read(into buffer: AVAudioPCMBuffer) throws -> Bool {
        guard let converter else {
            guard file.framePosition < file.length else { return false }
            try file.read(into: buffer)
            return buffer.frameLength > 0
        }
        var readError: Error?
        var convertError: NSError?
        let result = converter.convert(to: buffer, error: &convertError) { [file, source] _, status in
            do {
                if file.framePosition < file.length {
                    try file.read(into: source)
                    if source.frameLength > 0 {
                        status.pointee = .haveData
                        return source
                    }
                }
            } catch {
                readError = error
            }
            status.pointee = .endOfStream
            return nil
        }
        if let readError { throw readError }
        if let convertError { throw convertError }
        guard result != .error else { throw CocoaError(.fileReadCorruptFile) }
        return buffer.frameLength > 0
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

    fileprivate static func encode(_ input: ExportReader, to destination: URL) throws {
        guard let lame = lame_init() else { throw Failure.setup }
        defer { lame_close(lame) }
        let rate = Int32(input.format.sampleRate)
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
        guard let buffer = AVAudioPCMBuffer(pcmFormat: input.format, frameCapacity: block) else {
            throw Failure.setup
        }
        let capacity = Int(block) * 5 / 4 + 7_200 // LAME's worst case for one block
        var out = [UInt8](repeating: 0, count: capacity)
        while try input.read(into: buffer) {
            try Task.checkCancellation()
            let frames = Int32(buffer.frameLength)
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
