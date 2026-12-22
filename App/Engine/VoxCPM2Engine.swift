// VoxCPM2 engine (Pro, 48 kHz) on MLX, through soniqo/speech-swift's VoxCPM2TTS module (Apache-2.0).
// Runs on the Apple GPU of iPhones, iPads and Macs with enough memory (iOS 18+). Weights (Apache-2.0):
// aufklarer/VoxCPM2-MLX-int8 (8-bit) and aufklarer/VoxCPM2-MLX-bf16 (FP16), pinned in RemoteFiles.swift.
#if canImport(VoxCPM2TTS)
import Foundation
import TTSCore
import VoxCPM2TTS

/// VoxCPM2 has no built-in speakers. Each preset voice in VoiceCatalog is cloned from a short reference clip that
/// ships with the app (reference audio plus the same clip as a spoken prompt with its transcript), with a fixed
/// seed, so a voice stays the same across every chunk and every reading.
final class VoxCPM2Engine: SpeechEngine, @unchecked Sendable {
    let model: ModelID = .voxcpm2
    let sampleRate = 48_000
    let usesGPU = true
    /// Shorter chunks start playing sooner; the model itself takes much longer text.
    let maxChunkCharacters = 300
    let defaultVoiceID = VoiceCatalog.defaultVoice(for: .voxcpm2)

    /// The reference clips are read at the model's encoder rate.
    private static let referenceSampleRate: Double = 16_000

    private var tts: VoxCPM2TTSModel?
    private(set) var loadedVariant: ModelVariant?
    private var references: [String: [Float]] = [:]

    var isLoaded: Bool { tts != nil }
    var voices: [VoiceOption] {
        guard isLoaded else { return [] }
        let mine = CustomVoiceLibrary.load(from: AppPaths.customVoices).voices.filter(\.hasRecording)
        return mine.map { VoiceOption(id: $0.id, name: $0.name, detail: "Your voice", group: "Your voices") } + VoiceCatalog.voxcpm2
    }

    /// `directory` holds config.json, model.safetensors and the tokenizer files (ModelStore downloads them).
    func load(_ variant: ModelVariant, from directory: URL, progress: @escaping @Sendable (Double, String) -> Void) async throws {
        if loadedVariant == variant, tts != nil { return }
        unload()
        let weights = directory.appendingPathComponent("model.safetensors")
        guard FileManager.default.fileExists(atPath: weights.path) else { throw EngineError.missingFiles }
        progress(0.05, "Loading VoxCPM2…")
        let loaded = try await VoxCPM2TTSModel.fromPretrained(
            modelId: variant.precision == .fp16 ? "aufklarer/VoxCPM2-MLX-bf16" : VoxCPM2TTSModel.int8ModelId,
            cacheDir: directory,
            tokenizerDirectory: directory,
            offlineMode: true,
            // 8-bit: quantized layers stay 8-bit, the rest runs in FP32 (the library's default on Apple GPUs).
            // FP16: the full checkpoint kept in half precision, so it fits in less memory than FP32.
            weightPrecision: variant.precision == .fp16 ? .float16 : .automatic
        ) { fraction, _ in
            progress(0.05 + 0.9 * fraction, "Loading VoxCPM2…")
        }
        tts = loaded
        loadedVariant = variant
        progress(1, "Ready")
    }

    func unload() {
        tts?.unload()
        tts = nil
        loadedVariant = nil
        references = [:]
    }

    func synthesize(_ text: String, voice: String, speed: Float) async throws -> [Float] {
        guard let tts else { throw EngineError.notLoaded }
        if voice.hasPrefix(CustomVoice.idPrefix), let mine = try yourVoice(voice) {
            // "Your voices": the recording as the voice, and with its words also as a spoken prompt (closest copy).
            let audio = try await tts.generateVoxCPM2(
                text: text,
                refAudio: mine.recording,
                promptText: mine.transcript,
                promptAudio: mine.transcript == nil ? nil : mine.recording,
                seed: Self.seed(for: voice)
            )
            guard !audio.isEmpty else { throw EngineError.generationFailed }
            return VoiceMastering.master(audio)
        }
        let voiceID = VoiceCatalog.voxcpm2.contains { $0.id == voice } ? voice : defaultVoiceID
        let reference = try reference(for: voiceID)
        // VoxCPM2 has no speed control; the speed setting doesn't apply to it.
        let audio = try await tts.generateVoxCPM2(
            text: text,
            refAudio: reference,
            promptText: VoiceCatalog.voxcpm2ReferenceText,
            promptAudio: reference,
            seed: Self.seed(for: voiceID)
        )
        guard !audio.isEmpty else { throw EngineError.generationFailed }
        // The model speaks very quietly, and these voices have sharp s sounds.
        return VoiceMastering.master(audio, treble: -6)
    }

    /// A recording from "Your voices" (16 kHz) and what was said in it. Nil when the voice is gone.
    private func yourVoice(_ id: String) throws -> (recording: [Float], transcript: String?)? {
        guard let voice = CustomVoiceLibrary.load(from: AppPaths.customVoices).voices.first(where: { $0.id == id }),
              let file = voice.recordingFile else { return nil }
        let samples: [Float]
        if let cached = references[id] {
            samples = cached
        } else {
            let url = AppPaths.voiceRecordings.appendingPathComponent(file)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            samples = try AudioLoader.load(url, sampleRate: Self.referenceSampleRate, maxSeconds: CustomVoice.maxSeconds).samples
            references[id] = samples
        }
        let transcript = voice.transcript?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (samples, transcript?.isEmpty == false ? transcript : nil)
    }

    private func reference(for voice: String) throws -> [Float] {
        if let cached = references[voice] { return cached }
        guard let url = VoiceCatalog.voxcpm2ReferenceURL(voice: voice) else { throw EngineError.missingFiles }
        let samples = try AudioLoader.load(url, sampleRate: Self.referenceSampleRate, maxSeconds: 20).samples
        references[voice] = samples
        return samples
    }

    /// A stable seed per voice (not String.hashValue, which changes every launch).
    private static func seed(for voice: String) -> UInt64 {
        voice.unicodeScalars.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
    }
}
#endif
