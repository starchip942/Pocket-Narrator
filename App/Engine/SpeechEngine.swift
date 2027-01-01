import Foundation
import TTSCore

/// One voice a model offers.
struct VoiceOption: Identifiable, Hashable, Sendable {
    let id: String          // the engine's own voice ID ("af_heart", "savannah", "default")
    let name: String        // "Heart"
    let detail: String      // "Female"
    var group: String = ""  // "English, American", "French"

    var label: String { detail.isEmpty ? name : "\(name), \(detail)" }
}

/// What every model engine provides. The app loads one engine at a time (spec §4).
/// Engines aren't thread-safe: GenerationController calls them from one task at a time.
protocol SpeechEngine: AnyObject, Sendable {
    var model: ModelID { get }
    /// Which engine this is. Usually the model's name; imported-only engines (Piper) have their own.
    var engineID: String { get }
    var sampleRate: Int { get }
    /// Max characters per call; the chunker never sends more.
    var maxChunkCharacters: Int { get }
    var isLoaded: Bool { get }
    var loadedVariant: ModelVariant? { get }
    /// Voices of the loaded model (empty until loaded).
    var voices: [VoiceOption] { get }
    var defaultVoiceID: String { get }

    /// Runs on the GPU, which iOS only allows while the app is open (or when the system grants it).
    var usesGPU: Bool { get }

    /// Load from `directory` (bundled or downloaded files). `progress` gets 0...1 and a short status.
    func load(_ variant: ModelVariant, from directory: URL, progress: @escaping @Sendable (Double, String) -> Void) async throws
    func unload()
    /// One chunk of text → mono Float32 at `sampleRate`. Call off the main thread. Engines with a blocking
    /// API implement this synchronously; that still satisfies the async requirement.
    func synthesize(_ text: String, voice: String, speed: Float) async throws -> [Float]
    /// A chance to adjust a whole reading before it's split (after numbers become words). Piper voices use it
    /// to learn words their word list lacks. Returns the text to read.
    func prepareText(_ text: String) async -> String
}

extension SpeechEngine {
    var engineID: String { model.rawValue }
    var usesGPU: Bool { false }
    func prepareText(_ text: String) async -> String { text }
}

enum EngineError: LocalizedError {
    case notCompiledIn(ModelID)
    case variantNotAvailable
    case notLoaded
    case missingFiles
    case generationFailed
    case notEnoughMemory
    case damagedVoice

    var errorDescription: String? {
        switch self {
        case .notCompiledIn(let model): return "\(model.displayName) isn't included in this build yet."
        case .variantNotAvailable: return "This version of the model isn't available yet."
        case .notLoaded: return "The voice model isn't loaded."
        case .missingFiles: return "Some model files are missing. Delete it in Settings > Downloaded Models and download it again."
        case .damagedVoice: return "This voice's files are damaged or aren't a Piper voice. Delete it and add it again."
        case .notEnoughMemory: return "There isn't enough free memory right now. Close other apps and try again."
        case .generationFailed: return "The voice didn't produce any audio for this text."
        }
    }
}

/// Creates the engine for a model, if this build includes it.
enum EngineRegistry {
    static func makeEngine(for model: ModelID) -> SpeechEngine? {
        switch model {
        case .kokoro:
            return KokoroEngine()
        case .zonos3Mini:
            #if canImport(Zonos3Core)
            return Zonos3Engine()
            #else
            return nil
            #endif
        case .caramel2:
            #if canImport(CaramelTTS)
            return Caramel2Engine()
            #else
            return nil
            #endif
        case .phonon:
            #if canImport(PhononTTS)
            return PhononEngine()
            #else
            return nil
            #endif
        case .voxcpm2:
            #if canImport(VoxCPM2TTS)
            return VoxCPM2Engine()
            #else
            return nil
            #endif
        }
    }

    /// The engine for an imported model, if this build can run that kind.
    static func makeEngine(for kind: ImportKind) -> SpeechEngine? {
        switch kind {
        case .piper:
            #if canImport(SherpaOnnx)
            return PiperEngine()
            #else
            return nil
            #endif
        case .zonos3:
            return makeEngine(for: .zonos3Mini)
        }
    }

    /// The imports this build has engines for.
    static var importKinds: Set<ImportKind> { Set(ImportKind.allCases.filter(canRunImports)) }

    static func canRunImports(of kind: ImportKind) -> Bool {
        switch kind {
        case .piper:
            #if canImport(SherpaOnnx)
            return true
            #else
            return false
            #endif
        case .zonos3: return isIncluded(.zonos3Mini)
        }
    }

    /// True if the engine code for this model is compiled into the app.
    static func isIncluded(_ model: ModelID) -> Bool {
        switch model {
        case .kokoro: return true
        case .zonos3Mini:
            #if canImport(Zonos3Core)
            return true
            #else
            return false
            #endif
        case .caramel2:
            #if canImport(CaramelTTS)
            return true
            #else
            return false
            #endif
        case .phonon:
            #if canImport(PhononTTS)
            return true
            #else
            return false
            #endif
        case .voxcpm2:
            #if canImport(VoxCPM2TTS)
            return true
            #else
            return false
            #endif
        }
    }
}
