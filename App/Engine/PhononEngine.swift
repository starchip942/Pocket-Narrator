// Phonon 31M engine (Pro, light): Gradium's Swift package (github.com/gradium-ai/xn-ptts, MIT or Apache-2.0) on Core ML,
// mostly on the Neural Engine. Model: gradium/phonon-31m-en, voices: gradium/phonon-voices, both Apache-2.0.
// Compiled only when that package is in the project (project.yml). See docs/PRO-MODELS.md.
#if canImport(PhononTTS)
import Foundation
import PhononTTS
import TTSCore

final class PhononEngine: SpeechEngine, @unchecked Sendable {
    let model: ModelID = .phonon
    /// What comes out: 48 kHz with the upscaler, Phonon's own 24 kHz without it.
    var sampleRate: Int { upscaler == nil ? Int(Phonon.sampleRate) : VoiceUpscaler.outputRate }
    let maxChunkCharacters = 300
    let defaultVoiceID = VoiceCatalog.defaultVoice(for: .phonon)

    private var tts: Phonon?
    private var upscaler: VoiceUpscaler?
    private(set) var loadedVariant: ModelVariant?

    var isLoaded: Bool { tts != nil }
    var voices: [VoiceOption] { isLoaded ? VoiceCatalog.phonon : [] }

    func load(_ variant: ModelVariant, from directory: URL, progress: @escaping @Sendable (Double, String) -> Void) async throws {
        if loadedVariant == variant, tts != nil { return }
        unload()
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("bundle.json").path)
        else { throw EngineError.missingFiles }
        // The first load prepares the model for this device (about 10 seconds on an iPhone 16 Pro) and keeps the result
        // next to the files; later ones take under a second.
        progress(0.1, "Loading Phonon…")
        do {
            tts = try await Phonon.load(models: directory, language: .english)
        } catch {
            // If the app was closed while preparing, half a result is left behind and never loads. Make it again, once.
            guard Self.removePrepared(in: directory) else { throw error }
            tts = try await Phonon.load(models: directory, language: .english)
        }
        // Phonon makes 24 kHz audio like Kokoro. The upscaler comes with Kokoro, inside the app.
        if let file = AppPaths.bundledModelDirectory(folderName: "Kokoro")?.appendingPathComponent("lavasr.safetensors") {
            upscaler = try? VoiceUpscaler(file: file)
        }
        loadedVariant = variant
        progress(1, "Ready")
    }

    func unload() {
        tts = nil
        upscaler = nil
        loadedVariant = nil
    }

    /// The speed setting doesn't apply: the model sets its own pace.
    func synthesize(_ text: String, voice: String, speed: Float) async throws -> [Float] {
        guard let tts else { throw EngineError.notLoaded }
        let option = VoiceCatalog.phonon.first { $0.id == voice } ?? VoiceCatalog.phonon.first { $0.id == defaultVoiceID }
        // The model's voice files are named after the voices.
        guard let name = option?.name, tts.voices.contains(name) else { throw EngineError.missingFiles }
        if tts.voice != name { try await tts.setVoice(name) }
        let raw = try await tts.synthesize(text)
        try Task.checkCancellation() // a cancelled pass returns what it had so far
        // Phonon ends every pass with over half a second of silence. Keep the same pauses as Kokoro's.
        var samples = KokoroPhrasing.trimmed(raw, sampleRate: Int(Phonon.sampleRate))
        if samples.isEmpty, text.contains(where: \.isLetter) { throw EngineError.generationFailed }
        samples += [Float](repeating: 0, count: Int(Phonon.sampleRate * KokoroPhrasing.pause(after: text)))
        return VoiceMastering.master(upscaler?.process(samples) ?? samples, sampleRate: sampleRate)
    }

    /// Deletes the prepared (.mlmodelc) copies. False if there were none.
    private static func removePrepared(in directory: URL) -> Bool {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let prepared = files.filter { $0.pathExtension == "mlmodelc" }
        prepared.forEach { try? FileManager.default.removeItem(at: $0) }
        return !prepared.isEmpty
    }
}
#endif
