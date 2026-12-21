// Caramel 2 engine (Pro, 48 kHz) on MLX, through our own Swift port in Packages/CaramelTTS. Model and original code:
// naklecha/caramel-2 by Cloudy (https://cloudy.so), Apache-2.0. Weights pinned in RemoteFiles.swift.
#if canImport(CaramelTTS)
import CaramelTTS
import Foundation
import TTSCore

final class Caramel2Engine: SpeechEngine, @unchecked Sendable {
    let model: ModelID = .caramel2
    let sampleRate = CaramelModel.sampleRate
    let usesGPU = true
    /// Measured (docs/PRO-MODELS.md): parts of this length had the fewest mistakes, and shorter ones only add joins.
    let maxChunkCharacters = 300
    let defaultVoiceID = VoiceCatalog.defaultVoice(for: .caramel2)

    private var tts: CaramelModel?
    private(set) var loadedVariant: ModelVariant?

    var isLoaded: Bool { tts != nil }
    var voices: [VoiceOption] { isLoaded ? VoiceCatalog.caramel : [] }

    func load(_ variant: ModelVariant, from directory: URL, progress: @escaping @Sendable (Double, String) -> Void) async throws {
        if loadedVariant == variant, tts != nil { return }
        unload()
        let files = ["config.json", "tokenizer.json", "model.safetensors", "vocoder.safetensors", "voices.safetensors"]
        guard files.allSatisfy({ FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) })
        else { throw EngineError.missingFiles }
        progress(0.1, "Loading Caramel 2…")
        tts = try CaramelModel.load(directory: directory)
        loadedVariant = variant
        progress(1, "Ready")
    }

    func unload() {
        guard tts != nil else { return }
        tts = nil
        loadedVariant = nil
        CaramelModel.freeMemory()
    }

    /// The speed setting doesn't apply: the model sets its own pace.
    func synthesize(_ text: String, voice: String, speed: Float) async throws -> [Float] {
        guard let tts else { throw EngineError.notLoaded }
        let (speaker, tone) = CaramelVoice.parse(voice)
        // One version of each part: up to four and picking the cleanest read no more accurately, and took longer.
        return try tts.speak(text, speaker: speaker, tone: tone)
    }
}
#endif
