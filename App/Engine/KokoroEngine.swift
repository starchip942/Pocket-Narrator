import CoreML
import Foundation
import KokoroTTS
import TTSCore

/// Kokoro via soniqo/speech-swift (Core ML, Neural Engine). Free tier; must run on iPhone 11 (spec §2).
final class KokoroEngine: SpeechEngine, @unchecked Sendable {
    let model: ModelID = .kokoro
    let sampleRate = KokoroTTSModel.outputSampleRate // 24 kHz, never downsampled
    let maxChunkCharacters = 300
    let defaultVoiceID = "am_adam"

    private var tts: KokoroTTSModel?
    private(set) var loadedVariant: ModelVariant?

    var isLoaded: Bool { tts != nil }

    /// All voices in the loaded model (labels come from VoiceCatalog).
    var voices: [VoiceOption] {
        let known = Dictionary(uniqueKeysWithValues: VoiceCatalog.kokoro.map { ($0.id, $0) })
        return (tts?.availableVoices ?? []).map { known[$0] ?? Self.option(for: $0) }
    }

    func load(_ variant: ModelVariant, from directory: URL, progress: @escaping @Sendable (Double, String) -> Void) async throws {
        if loadedVariant == variant, tts != nil { return }
        unload()
        progress(0, "Loading Kokoro…")
        // Files are already on disk (bundled or downloaded by ModelStore), so always load offline.
        let units = Self.computeUnitsForThisLaunch()
        Self.markLoading(true)
        defer { Self.markLoading(false) }
        tts = try await KokoroTTSModel.fromPretrained(
            cacheDir: directory,
            offlineMode: true,
            computeUnits: units,
            warmUp: true,
            progressHandler: { fraction, status in progress(fraction, status) }
        )
        loadedVariant = variant
    }

    // MARK: - Safe loading
    //
    // On iPadOS 27.0.1 (iPad M5) Core ML ran Kokoro on the GPU and Metal aborted the app during the warm-up
    // (MTLReportFailure in MPSGraph, TestFlight build 5). An abort can't be caught, so:
    // 1. Kokoro runs on the Neural Engine and CPU, never the GPU.
    // 2. If a load ever doesn't finish (the app died during it), later launches of this build use the CPU only.
    //    A new build tries the Neural Engine again.

    // Small marker files, written straight to disk: UserDefaults may not reach the disk before an abort.
    private static var folder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    private static var loadingFile: URL { folder.appendingPathComponent("kokoro-loading.txt") }
    private static var cpuOnlyFile: URL { folder.appendingPathComponent("kokoro-cpu-only.txt") }
    private static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0" }

    private static func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    static func computeUnitsForThisLaunch() -> MLComputeUnits {
        if read(loadingFile) == build { try? build.write(to: cpuOnlyFile, atomically: true, encoding: .utf8) }
        return read(cpuOnlyFile) == build ? .cpuOnly : .cpuAndNeuralEngine
    }

    private static func markLoading(_ loading: Bool) {
        if loading {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? build.write(to: loadingFile, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(at: loadingFile)
        }
    }

    func unload() {
        tts = nil
        loadedVariant = nil
    }

    func synthesize(_ text: String, voice: String, speed: Float) throws -> [Float] {
        guard let tts else { throw EngineError.notLoaded }
        return try tts.synthesize(text: text, voice: voice, language: "en", speed: speed)
    }

    /// Fallback label for a voice VoiceCatalog doesn't know: "af_heart" → Heart, US · Female.
    static func option(for id: String) -> VoiceOption {
        let parts = id.split(separator: "_", maxSplits: 1)
        guard parts.count == 2, parts[0].count == 2 else { return VoiceOption(id: id, name: id, detail: "") }
        let code = Array(parts[0])
        let accent = code[0] == "a" ? "US" : (code[0] == "b" ? "UK" : String(code[0]).uppercased())
        let gender = code[1] == "f" ? "Female" : (code[1] == "m" ? "Male" : "")
        let name = parts[1].prefix(1).uppercased() + parts[1].dropFirst()
        return VoiceOption(id: id, name: name, detail: [accent, gender].filter { !$0.isEmpty }.joined(separator: " · "))
    }
}
