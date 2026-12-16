import AVFoundation
import Foundation

/// Plays audio chunks as soon as they're ready (streaming), keeps playing in the background,
/// and pauses/resumes around phone calls and other interruptions.
@MainActor
final class SpeechPlayer {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var format: AVAudioFormat?
    private var pendingBuffers = 0
    private var finishedScheduling = false
    /// Bumped for every job, so "played" callbacks from a stopped job don't count against the next one.
    private var jobNumber = 0
    /// True between start() and stop(): only then does stop() hand the audio session back.
    private var sessionActive = false
    private var onFinished: (() -> Void)?
    private var interruptionObserver: NSObjectProtocol?
    private var configObserver: NSObjectProtocol?
    /// Tells the controller when a phone call etc. paused (true) or resumed (false) playback.
    var onInterruption: ((Bool) -> Void)?

    init() {
        engine.attach(node)
        // Route changes (AirPods ↔ speaker, CarPlay) stop the engine; restart it so queued audio keeps playing.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.onFinished != nil, !self.engine.isRunning else { return }
                try? self.engine.start()
                self.node.play()
            }
        }
        #if os(iOS)
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let info = note.userInfo
            Task { @MainActor in self?.handleInterruption(info) }
        }
        #endif
    }

    /// Start a new job at the model's native sample rate (24 / 44.1 / 48 kHz; never resampled by us).
    func start(sampleRate: Int, onFinished: @escaping () -> Void) throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
        #endif

        if format?.sampleRate != Double(sampleRate) {
            node.stop()
            engine.stop()
            engine.disconnectNodeOutput(node)
            let newFormat = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate), channels: 1)!
            engine.connect(node, to: engine.mainMixerNode, format: newFormat)
            format = newFormat
        }
        if !engine.isRunning { try engine.start() }
        jobNumber += 1
        sessionActive = true
        pendingBuffers = 0
        finishedScheduling = false
        self.onFinished = onFinished
        node.play()
    }

    /// Queue samples right after whatever is already queued.
    func enqueue(_ samples: [Float]) {
        guard !samples.isEmpty, let format,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            buffer.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
        }
        pendingBuffers += 1
        let job = jobNumber
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in self?.bufferFinished(job: job) }
        }
    }

    /// No more chunks are coming; `onFinished` runs once the queue drains.
    func finishScheduling() {
        finishedScheduling = true
        checkDone()
    }

    func stop() {
        onFinished = nil
        jobNumber += 1 // callbacks from the buffers dropped below belong to no job now
        node.stop()
        engine.stop()
        pendingBuffers = 0
        finishedScheduling = false
        #if os(iOS)
        // Only if this player had the session: a save-only reading never started it, and deactivating
        // would cut off a Library clip that's playing.
        if sessionActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        #endif
        sessionActive = false
    }

    var isPaused: Bool { engine.isRunning && !node.isPlaying }

    func pause() { node.pause() }

    func resume() {
        if !engine.isRunning { try? engine.start() }
        node.play()
    }

    /// Chunks queued but not yet played (used for back-pressure).
    var queuedBufferCount: Int { pendingBuffers }

    private func bufferFinished(job: Int) {
        guard job == jobNumber else { return }
        pendingBuffers = max(0, pendingBuffers - 1)
        checkDone()
    }

    private func checkDone() {
        guard finishedScheduling, pendingBuffers == 0, let done = onFinished else { return }
        onFinished = nil
        done()
    }

    #if os(iOS)
    private func handleInterruption(_ info: [AnyHashable: Any]?) {
        guard let raw = info?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            node.pause()
            if onFinished != nil { onInterruption?(true) }
        case .ended:
            let optionsRaw = info?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            if AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume), onFinished != nil {
                try? AVAudioSession.sharedInstance().setActive(true)
                resume()
                onInterruption?(false)
            }
        @unknown default:
            break
        }
    }
    #endif
}

/// Appends chunks to a lossless file on disk, so RAM stays flat for any text length (spec §5–6).
final class GenerationFileWriter {
    let url: URL
    private let file: AVAudioFile
    private let format: AVAudioFormat
    private(set) var framesWritten: Int = 0

    init(url: URL, sampleRate: Int) throws {
        self.url = url
        format = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate), channels: 1)!
        // Core Audio Format, 32-bit float PCM: lossless and fast to append.
        file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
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
