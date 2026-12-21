import Foundation
import Observation
import TTSCore

/// "Your voices" (Pro), made from a 20–30 second recording. Everything stays on the device:
/// - the recording (first 30 s, Application Support/VoiceRecordings): VoxCPM2 speaks from it,
/// - what was said in it (on-device speech recognition): makes VoxCPM2's copy closer,
/// - a 192-number ZONOS3-Mini voice print, when ZONOS3-Mini is downloaded (made later from the recording otherwise).
/// Tested with real speakers: docs/VOICE-CLONING.md.
@MainActor
@Observable
final class CustomVoiceStore {
    enum Phase: Equatable {
        case idle
        case working(String)
        case failed(String)
    }

    private(set) var voices: [CustomVoice] = []
    private(set) var phase: Phase = .idle

    private let controller: GenerationController
    private let settings: AppSettings

    init(controller: GenerationController, settings: AppSettings) {
        self.controller = controller
        self.settings = settings
        voices = CustomVoiceLibrary.load(from: AppPaths.customVoices).voices
        // Recordings of someone's voice left from a sheet that was closed without making a voice.
        let temporary = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? []
        where name.hasPrefix("voice-") && name.hasSuffix(".wav") {
            try? FileManager.default.removeItem(at: temporary.appendingPathComponent(name))
        }
    }

    var isWorking: Bool { if case .working = phase { return true } else { return false } }

    /// Makes a voice from a recording or an audio file. `deleteSource` removes the temporary recording once the voice
    /// is made (the part that's kept is saved separately); after a failure it's still there to try again. Cancelling
    /// the task makes nothing. Returns the voice and the model it's set up for.
    @discardableResult
    func add(name: String, audio url: URL, deleteSource: Bool) async -> CustomVoice? {
        guard !isWorking else { return nil }
        phase = .working("Reading the recording…")
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let id = CustomVoice.idPrefix + UUID().uuidString.lowercased()
        let fileName = id + ".wav"
        let kept = AppPaths.voiceRecordings.appendingPathComponent(fileName)
        // Stays a temporary file until the voice is saved, so a crash can't leave a recording nobody can see or delete.
        let draft = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(id).wav")
        defer { try? FileManager.default.removeItem(at: draft) }
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try AudioLoader.load(url, sampleRate: 44_100, maxSeconds: CustomVoice.maxSeconds)
            }.value
            if let problem = CustomVoice.lengthProblem(seconds: loaded.seconds) { phase = .failed(problem); return nil }
            if (loaded.samples.map(abs).max() ?? 0) < 0.01 { phase = .failed("The recording is silent. Check the microphone and try again."); return nil }
            try await Task.detached(priority: .userInitiated) {
                try RecordingWriter.write(loaded.samples, sampleRate: 44_100, to: draft)
            }.value

            phase = .working("Listening to the words…")
            let transcript = await RecordingTranscriber.transcribe(draft)
            try Task.checkCancellation()

            // ZONOS3-Mini voice print now if it's downloaded; otherwise ZONOS makes it from the recording later.
            var print: [Float] = []
            if controller.canMakeVoicePrint {
                phase = .working("Learning the voice…")
                print = (try? await controller.makeVoicePrint(pcm44100: loaded.samples)) ?? []
            }

            try Task.checkCancellation()
            try FileManager.default.createDirectory(at: AppPaths.voiceRecordings, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: draft, to: kept)
            var library = CustomVoiceLibrary(voices: voices)
            let voice = CustomVoice(id: id, name: library.uniqueName(name), embedding: print,
                                    recordingFile: fileName, transcript: transcript)
            library.voices.insert(voice, at: 0)
            try library.save(to: AppPaths.customVoices)
            voices = library.voices
            if deleteSource { try? FileManager.default.removeItem(at: url) }
            phase = .idle
            return voice
        } catch {
            try? FileManager.default.removeItem(at: kept)
            phase = error is CancellationError ? .idle : .failed("Couldn't make the voice: \(error.localizedDescription)")
            return nil
        }
    }

    func rename(_ voice: CustomVoice, to name: String) {
        guard let index = voices.firstIndex(where: { $0.id == voice.id }) else { return }
        let others = CustomVoiceLibrary(voices: voices.filter { $0.id != voice.id })
        var updated = voices
        updated[index].name = others.uniqueName(name)
        let library = CustomVoiceLibrary(voices: updated)
        try? library.save(to: AppPaths.customVoices)
        voices = library.voices
    }

    func delete(_ voice: CustomVoice) {
        let library = CustomVoiceLibrary(voices: voices.filter { $0.id != voice.id })
        try? library.save(to: AppPaths.customVoices)
        voices = library.voices
        if let file = voice.recordingFile { try? FileManager.default.removeItem(at: AppPaths.voiceRecordings.appendingPathComponent(file)) }
        for model in Self.models where settings.voice(for: model) == voice.id {
            settings.setVoice(VoiceCatalog.defaultVoice(for: model), for: model)
        }
    }

    func clearError() { if case .failed = phase { phase = .idle } }

    /// The models that can speak in "Your voices".
    static let models: [ModelID] = [ModelID.voxcpm2, .zonos3Mini].filter(EngineRegistry.isIncluded)

    /// The model a voice should speak with: the preferred one if it can use the voice, else any that can.
    func model(for voice: CustomVoice, preferring best: ModelID) -> ModelID {
        let canUse = { (m: ModelID) in self.options(for: m).contains { $0.id == voice.id } }
        if canUse(best) { return best }
        return Self.models.first(where: canUse) ?? best
    }

    /// For the voice picker. VoxCPM2 needs the recording; ZONOS3-Mini makes a voice print from it if needed.
    func options(for model: ModelID) -> [VoiceOption] {
        let usable: [CustomVoice]
        switch model {
        case .voxcpm2: usable = voices.filter(\.hasRecording)
        case .zonos3Mini: usable = voices
        default: usable = []
        }
        return usable.map { VoiceOption(id: $0.id, name: $0.name, detail: "Your voice", group: "Your voices") }
    }

    /// "VoxCPM2 and ZONOS3-Mini" for a voice's row.
    func modelsLabel(for voice: CustomVoice) -> String {
        Self.models.filter { !options(for: $0).filter { $0.id == voice.id }.isEmpty }
            .map(\.displayName).joined(separator: " and ")
    }
}
