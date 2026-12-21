// ZONOS3-Mini engine (Pro). Uses the MIT-licensed Swift-MLX port github.com/xocialize/mlx-zonos3-tts-swift with
// our 8-bit build of Zyphra's Apache-2.0 weights (HydroLabs/ZONOS3-Mini-swift-q8). See docs/PRO-MODELS.md.
// Also runs imported ZONOS3-Mini folders in the same format, and the user's own voices (CustomVoice).
#if canImport(Zonos3Core)
import Foundation
import MLX
import TTSCore
import Zonos3Core

final class Zonos3Engine: SpeechEngine, @unchecked Sendable {
    let model: ModelID = .zonos3Mini
    let sampleRate = 44_100
    let usesGPU = true
    /// The port has no text normalization and a 2000-frame cap (~133 s) per call; keep calls short.
    let maxChunkCharacters = 280
    private(set) var defaultVoiceID = "savannah"

    private var tts: Zonos3TTS?
    private var embeddings: [String: [Float]] = [:]
    private(set) var voices: [VoiceOption] = []
    private(set) var loadedVariant: ModelVariant?
    private var customVoicesDate: Date?

    var isLoaded: Bool { tts != nil }

    func load(_ variant: ModelVariant, from directory: URL, progress: @escaping @Sendable (Double, String) -> Void) async throws {
        if loadedVariant == variant, tts != nil { return }
        unload()
        progress(0.1, "Loading ZONOS3-Mini…")
        tts = try Zonos3TTS(directory: directory)
        progress(0.8, "Loading voices…")
        try loadVoices(from: directory.appendingPathComponent("voices.json"))
        loadedVariant = variant
        progress(1, "Ready")
    }

    func unload() {
        tts = nil
        embeddings = [:]
        voices = []
        loadedVariant = nil
        customVoicesDate = nil
        MLX.Memory.clearCache() // give the memory back to iOS right away
    }

    func synthesize(_ text: String, voice: String, speed: Float) throws -> [Float] {
        guard let tts else { throw EngineError.notLoaded }
        if voice.hasPrefix(CustomVoice.idPrefix) { refreshCustomVoices() }
        var options = SynthesisOptions()
        options.seed = 1 // same take every time for the same text: consistent voice across chunks
        // ZONOS conditions speaking rate in UTF-8 bytes/second; ~15 is a normal pace.
        if abs(speed - 1) > 0.01 { options.conditions.speakingRate = Double(15 * speed) }
        // nil = the model's own default speaker (imported folders without voices.json).
        let embedding = embeddings[voice] ?? embeddings[defaultVoiceID]
        let result = try tts.synthesize(text: text, speakerEmbedding: embedding, options: options)
        return result.pcm
    }

    /// The 192-number voice print of a recording (mono, 44.1 kHz; the first 60 s are used).
    func embedSpeaker(pcm44100: [Float]) throws -> [Float] {
        guard let tts else { throw EngineError.notLoaded }
        return try tts.embedSpeaker(pcm44100: pcm44100)
    }

    private func voicePrint(fromRecordingOf voice: CustomVoice) -> [Float]? {
        guard let tts, let file = voice.recordingFile,
              let pcm = try? AudioLoader.load(AppPaths.voiceRecordings.appendingPathComponent(file), sampleRate: 44_100,
                                              maxSeconds: CustomVoice.maxSeconds).samples,
              let print = try? tts.embedSpeaker(pcm44100: pcm), print.count == CustomVoice.embeddingSize else { return nil }
        return print
    }

    /// Built-in voices from voices.json that are in VoiceCatalog.zonos (the rest don't read English reliably),
    /// plus the user's own voices. voices.json is optional for imported folders.
    private func loadVoices(from url: URL) throws {
        embeddings = [:]
        if FileManager.default.fileExists(atPath: url.path) {
            guard let doc = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
                  let list = doc["voices"] as? [[String: Any]] else { throw EngineError.missingFiles }
            let known = Set(VoiceCatalog.zonos.map(\.id))
            for entry in list {
                guard let id = (entry["id"] as? String)?.lowercased(), known.contains(id),
                      let values = entry["embedding"] as? [NSNumber] else { continue }
                embeddings[id] = values.map(\.floatValue)
            }
        }
        if embeddings[defaultVoiceID] == nil { defaultVoiceID = VoiceCatalog.zonos.first { embeddings[$0.id] != nil }?.id ?? "default" }
        refreshCustomVoices()
    }

    /// Re-reads CustomVoices.json when it changed (a voice was added while the model was loaded).
    private func refreshCustomVoices() {
        let url = AppPaths.customVoices
        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard date != customVoicesDate || voices.isEmpty else { return }
        customVoicesDate = date
        let custom = CustomVoiceLibrary.load(from: url).voices
        for voice in custom {
            if voice.hasVoicePrint {
                embeddings[voice.id] = voice.embedding
            } else if embeddings[voice.id] == nil, let print = voicePrint(fromRecordingOf: voice) {
                embeddings[voice.id] = print // made before ZONOS3-Mini was downloaded: print it now (kept in memory)
            }
        }
        voices = custom.filter { embeddings[$0.id] != nil }
            .map { VoiceOption(id: $0.id, name: $0.name, detail: "Your voice", group: "Your voices") }
            + VoiceCatalog.zonos.filter { embeddings[$0.id] != nil }
        if voices.isEmpty { voices = [VoiceOption(id: "default", name: "Default", detail: "", group: "Voices")] }
    }
}
#endif
