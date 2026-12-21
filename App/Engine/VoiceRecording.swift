import AVFoundation
import Foundation
import Observation
import TTSCore

/// Reads any audio file iOS can open (m4a, mp3, wav, caf, aiff...) as mono Float32 at a given sample rate.
enum AudioLoader {
    struct Loaded {
        let samples: [Float]
        let seconds: Double
    }

    /// Reads at most `maxSeconds` from the start.
    static func load(_ url: URL, sampleRate: Double = 44_100, maxSeconds: Double = 60) throws -> Loaded {
        let file = try AVAudioFile(forReading: url)
        let input = file.processingFormat
        guard let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: input, to: output) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let maxInputFrames = AVAudioFrameCount(min(Double(file.length), maxSeconds * input.sampleRate))
        guard maxInputFrames > 0, let source = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: maxInputFrames) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try file.read(into: source, frameCount: maxInputFrames)
        let capacity = AVAudioFrameCount(Double(source.frameLength) * sampleRate / input.sampleRate) + 1024
        guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var fed = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true
            status.pointee = .haveData
            return source
        }
        if let error { throw error }
        guard let channel = converted.floatChannelData?[0] else { throw CocoaError(.fileReadCorruptFile) }
        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(converted.frameLength)))
        return Loaded(samples: samples, seconds: Double(samples.count) / sampleRate)
    }
}

/// Records the reading for "Your voices": mono 44.1 kHz WAV in the temporary folder. Record, then Stop;
/// it stops by itself at 30 seconds (CustomVoice.maxSeconds), which is all that's kept.
@MainActor
@Observable
final class VoiceRecorder {
    static let maxSeconds: TimeInterval = CustomVoice.maxSeconds

    private(set) var isRecording = false { didSet { Self.isActive = isRecording } }
    /// True while any recording is running: nothing may play over it.
    private(set) static var isActive = false
    private(set) var elapsed: TimeInterval = 0
    /// Length of the finished recording.
    private(set) var recordedSeconds: TimeInterval = 0
    private(set) var level: Float = 0
    private(set) var recordedURL: URL?
    private(set) var message: String?

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var starting = false

    func start() async {
        guard !isRecording, !starting else { return } // a second tap while iOS asks for the microphone
        starting = true
        defer { starting = false }
        message = nil
        guard await AVAudioApplication.requestRecordPermission() else {
            message = "Microphone access is off. Turn it on in Settings > Privacy & Security > Microphone."
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
        ]
        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            #endif
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.record(forDuration: Self.maxSeconds) else { throw CocoaError(.fileWriteUnknown) }
            self.recorder = recorder
            if let old = recordedURL { try? FileManager.default.removeItem(at: old) } // "Record" again
            recordedURL = nil
            recordedSeconds = 0
            elapsed = 0
            isRecording = true
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
        } catch {
            message = "Couldn't start recording: \(error.localizedDescription)"
            restoreSession()
        }
    }

    func stop() {
        guard let recorder else { return }
        let length = max(elapsed, recorder.currentTime)
        recorder.stop()
        recordedSeconds = min(length, Self.maxSeconds)
        timer?.invalidate()
        timer = nil
        isRecording = false
        level = 0
        recordedURL = recorder.url
        self.recorder = nil
        restoreSession()
    }

    func discard() {
        if isRecording { stop() }
        if let recordedURL { try? FileManager.default.removeItem(at: recordedURL) }
        recordedURL = nil
        elapsed = 0
        recordedSeconds = 0
    }

    private func tick() {
        guard let recorder else { return }
        if !recorder.isRecording { stop(); return } // reached the time limit
        elapsed = recorder.currentTime
        recorder.updateMeters()
        level = max(0, min(1, (recorder.averagePower(forChannel: 0) + 50) / 50))
    }

    private func restoreSession() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        #endif
    }
}
