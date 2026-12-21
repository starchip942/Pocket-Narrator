import AVFoundation
import Foundation

/// Appends chunks to a lossless file on disk, so RAM stays flat for any text length (spec §5–6).
final class GenerationFileWriter {
    let url: URL
    private let file: AVAudioFile
    private let format: AVAudioFormat
    private(set) var framesWritten: Int = 0

    init(url: URL, sampleRate: Int) throws {
        self.url = url
        format = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate), channels: 1)!
        // Core Audio Format, 16-bit PCM: the same quality to the ear as 32-bit at half the space (an hour is 346 MB).
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Double(sampleRate), AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    func append(_ samples: [Float]) throws {
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            buffer.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
        }
        try file.write(from: buffer)
        framesWritten += samples.count
    }
}
