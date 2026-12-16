import AVFoundation
import Foundation
#if canImport(Speech)
import Speech
#endif

/// Writes down what was said in a voice recording, on the device only (Apple's on-device speech recognition).
/// VoxCPM2 copies a voice more closely when it knows the words in the recording (tested: 0.88 vs 0.83 similarity,
/// docs/VOICE-CLONING.md). Returns nil when recognition is off, not allowed, or can't run on the device: the voice
/// still works from the recording alone.
enum RecordingTranscriber {
    static func transcribe(_ url: URL) async -> String? {
        #if canImport(Speech)
        guard await authorized(),
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else { return nil }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true // never sent to Apple's servers
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        return await withCheckedContinuation { continuation in
            var finished = false
            let lock = NSLock()
            func finish(_ text: String?) {
                lock.lock(); defer { lock.unlock() }
                guard !finished else { return }
                finished = true
                continuation.resume(returning: text)
            }
            let task = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    finish(text.split(separator: " ").count >= 5 ? text : nil)
                } else if error != nil {
                    finish(nil)
                }
            }
            // A 30-second clip takes a few seconds; don't hang the voice on a stuck recognizer.
            DispatchQueue.global().asyncAfter(deadline: .now() + 45) {
                task.cancel()
                finish(nil)
            }
        }
        #else
        return nil
        #endif
    }

    #if canImport(Speech)
    private static func authorized() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
            }
        default: return false
        }
    }
    #endif
}

/// Saves the kept part of a voice recording: mono 16-bit WAV.
enum RecordingWriter {
    static func write(_ samples: [Float], sampleRate: Double, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { throw CocoaError(.fileWriteUnknown) }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        try file.write(from: buffer)
    }
}
