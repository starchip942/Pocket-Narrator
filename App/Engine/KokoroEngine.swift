import Foundation
import SherpaOnnx
#if canImport(SherpaOnnxC)
import SherpaOnnxC // the C types behind the Swift wrapper
#endif
import TTSCore

/// Kokoro v1.0, the full model (hexgrad/Kokoro-82M as ONNX), run by sherpa-onnx (Apache-2.0) on the CPU.
/// Free tier; must run on iPhone 11 (spec §2).
///
/// Each part of a reading goes to the model in one pass with its whole context (up to Kokoro's 510 sounds), the
/// way Kokoro is meant to run. The words are turned into Kokoro's sounds by Kokoro's own word guesser
/// (misaki dictionaries, then a small neural model for the rest; WordGuesser), and sherpa-onnx gets those
/// sounds directly, so no word is ever skipped.
///
/// Kokoro itself makes 24 kHz audio; VoiceUpscaler (LavaSR) then adds the high sounds it lacks, so readings are 48 kHz.
///
/// Each version (FP32, FP16, 8-bit) is an Apple-hosted asset pack; FP16 installs with the app. It replaced a Core ML
/// build that only took 5 seconds of speech per pass and sounded choppy.
final class KokoroEngine: SpeechEngine, @unchecked Sendable {
    let model: ModelID = .kokoro
    /// What comes out: 48 kHz with the upscaler, Kokoro's own 24 kHz without it.
    var sampleRate: Int { upscaler == nil ? modelRate : VoiceUpscaler.outputRate }
    /// What the model makes.
    private var modelRate = VoiceUpscaler.inputRate
    private var upscaler: VoiceUpscaler?
    let maxChunkCharacters = 300
    let defaultVoiceID = "am_adam"

    private var tts: SherpaOnnxOfflineTtsWrapper?
    private(set) var loadedVariant: ModelVariant?
    /// Sounds this model knows (tokens.txt). Anything else is dropped before a pass.
    private var symbols = Set<Character>()

    var isLoaded: Bool { tts != nil }

    /// Speaker IDs in the model's own order (its voices.bin, Kokoro v1.0).
    static let speakers = [
        "af_alloy", "af_aoede", "af_bella", "af_heart", "af_jessica", "af_kore", "af_nicole", "af_nova", "af_river",
        "af_sarah", "af_sky", "am_adam", "am_echo", "am_eric", "am_fenrir", "am_liam", "am_michael", "am_onyx",
        "am_puck", "am_santa", "bf_alice", "bf_emma", "bf_isabella", "bf_lily", "bm_daniel", "bm_fable", "bm_george",
        "bm_lewis", "ef_dora", "em_alex", "ff_siwis", "hf_alpha", "hf_beta", "hm_omega", "hm_psi", "if_sara",
        "im_nicola", "jf_alpha", "jf_gongitsune", "jf_nezumi", "jf_tebukuro", "jm_kumo", "pf_dora", "pm_alex",
        "pm_santa", "zf_xiaobei", "zf_xiaoni", "zf_xiaoxiao", "zf_xiaoyi", "zm_yunjian", "zm_yunxi", "zm_yunxia",
        "zm_yunyang", "em_santa",
    ]

    /// All voices in the loaded model, in the catalog's order (labels come from VoiceCatalog).
    var voices: [VoiceOption] {
        guard let tts else { return [] }
        let count = min(Int(tts.numSpeakers), Self.speakers.count)
        let present = Set(Self.speakers.prefix(count))
        let known = VoiceCatalog.kokoro.filter { present.contains($0.id) }
        let knownIDs = Set(known.map(\.id))
        return known + Self.speakers.prefix(count).filter { !knownIDs.contains($0) }.map(Self.option(for:))
    }

    /// The folder with Kokoro's word guesser: always the bundled copy (the asset packs hold only the model).
    @MainActor static func wordGuesserDirectory(models: ModelStore) -> URL? {
        AppPaths.bundledModelDirectory(folderName: "Kokoro")
            ?? models.variantToRun(.kokoro).flatMap { models.directory(for: $0) }
    }

    func load(_ variant: ModelVariant, from directory: URL, progress: @escaping @Sendable (Double, String) -> Void) async throws {
        if loadedVariant == variant, tts != nil { return }
        unload()
        progress(0, "Loading Kokoro…")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let modelName = ["model.onnx", "model.int8.onnx", "model.fp16.onnx"].first(where: files.contains)
            ?? files.sorted().first { $0.hasSuffix(".onnx") }
        // Voices and the sound list are bundled (BundledModels/Kokoro); the model file is in its asset pack.
        let shared = AppPaths.bundledModelDirectory(folderName: "Kokoro")
        func find(_ name: String) -> URL {
            let own = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: own.path) { return own }
            return shared?.appendingPathComponent(name) ?? own
        }
        let voicesURL = find("voices.bin")
        let tokensURL = find("tokens.txt")
        guard let modelName,
              FileManager.default.fileExists(atPath: voicesURL.path),
              FileManager.default.fileExists(atPath: tokensURL.path) else { throw EngineError.missingFiles }
        symbols = Self.readSymbols(tokensURL)

        // The word guesser lives in the bundled folder. Load it now so the first reading doesn't wait.
        let guesserDirectory = AppPaths.bundledModelDirectory(folderName: "Kokoro") ?? directory
        progress(0.1, "Loading Kokoro…")
        WordGuesser.shared.setKokoroDirectory(guesserDirectory)
        let guesserReady = WordGuesser.shared.warmUp()

        // Only needed when the guesser can't load: then sherpa-onnx reads plain text with this word list.
        let lexicon = guesserReady ? nil : [directory, guesserDirectory]
            .map { $0.appendingPathComponent("lexicon-us-en.txt") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        if !guesserReady, lexicon == nil { throw EngineError.missingFiles }

        progress(0.3, "Loading Kokoro…")
        let kokoro = sherpaOnnxOfflineTtsKokoroModelConfig(
            model: directory.appendingPathComponent(modelName).path,
            voices: voicesURL.path,
            tokens: tokensURL.path,
            lexicon: lexicon?.path ?? "",
            lang: "en-us")
        let threads = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount - 2))
        let modelConfig = sherpaOnnxOfflineTtsModelConfig(kokoro: kokoro, numThreads: threads)
        var config = sherpaOnnxOfflineTtsConfig(model: modelConfig)
        let wrapper = SherpaOnnxOfflineTtsWrapper(config: &config)
        guard wrapper.tts != nil else { throw EngineError.missingFiles }
        tts = wrapper
        modelRate = Int(wrapper.sampleRate)
        // A nicety: without its file Kokoro still reads, just as before.
        if modelRate == VoiceUpscaler.inputRate, let file = shared?.appendingPathComponent("lavasr.safetensors") {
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

    func synthesize(_ text: String, voice: String, speed: Float) throws -> [Float] {
        let samples = try speech(text, voice: voice, speed: speed)
        return upscaler?.process(samples) ?? samples
    }

    /// Kokoro's own sound, at `modelRate`.
    private func speech(_ text: String, voice: String, speed: Float) throws -> [Float] {
        guard let tts else { throw EngineError.notLoaded }
        let speaker = Self.speakers.firstIndex(of: voice) ?? Self.speakers.firstIndex(of: defaultVoiceID) ?? 0
        let safeSpeaker = min(speaker, max(0, Int(tts.numSpeakers) - 1))
        guard let marked = WordGuesser.shared.marked(for: text) else {
            // No word guesser: sherpa-onnx reads the text itself with the word list (load() made sure there is one).
            let config = SherpaOnnxGenerationConfigSwift(speed: speed, sid: safeSpeaker)
            let samples = tts.generateWithConfig(text: text, config: config, callback: nil, arg: nil).samples
            if samples.isEmpty, text.contains(where: \.isLetter) { throw EngineError.generationFailed }
            return samples
        }
        // Drop sounds the model doesn't know, keeping the capitals' positions in step.
        var kept: [Character] = []
        var newIndex: [Int] = []
        for c in marked.sounds {
            newIndex.append(kept.count)
            if symbols.isEmpty || symbols.contains(c) { kept.append(c) }
        }
        newIndex.append(kept.count)
        let emphasized = marked.emphasized.map { newIndex[$0.lowerBound]..<newIndex[$0.upperBound] }

        // The whole part in one pass (short pieces sound muffled), then PauseShaper lengthens Kokoro's own short
        // gaps at punctuation and lifts the words in capitals.
        var out: [Float] = []
        var offset = 0
        let all = String(kept)
        for pass in Self.passes(all) {
            let start = all.distance(from: all.startIndex, to: all.range(of: pass, range: all.index(all.startIndex, offsetBy: offset)..<all.endIndex)?.lowerBound ?? all.startIndex)
            offset = start + pass.count
            let local = emphasized.compactMap { r -> Range<Int>? in
                let lo = max(r.lowerBound, start) - start, hi = min(r.upperBound, start + pass.count) - start
                return lo < hi ? lo..<hi : nil
            }
            var config = SherpaOnnxGenerationConfigSwift(speed: speed, sid: safeSpeaker)
            config.phonemeCodepoints = [pass.unicodeScalars.map { Int32($0.value) }]
            let raw = Self.trimSilence(tts.generateWithConfig(text: "", config: config, callback: nil, arg: nil).samples,
                                       sampleRate: modelRate)
            out += PauseShaper.shape(raw, sampleRate: modelRate, sounds: pass, emphasized: local, speed: speed)
            let pause = PauseShaper.trailingPause(for: pass) / Double(max(0.5, speed))
            out += [Float](repeating: 0, count: Int(Double(modelRate) * pause))
        }
        if out.isEmpty, text.contains(where: \.isLetter) { throw EngineError.generationFailed }
        return out
    }

    /// Cuts the quiet start and end of a pass (keeping 20 ms), so the pauses between clauses are the ones we chose.
    static func trimSilence(_ samples: [Float], sampleRate: Int, threshold: Float = 0.006) -> [Float] {
        guard let first = samples.firstIndex(where: { abs($0) > threshold }),
              let last = samples.lastIndex(where: { abs($0) > threshold }) else { return [] }
        let margin = sampleRate / 50
        return Array(samples[max(0, first - margin)...min(samples.count - 1, last + margin)])
    }

    // MARK: - Helpers

    /// Kokoro takes at most 510 sounds per pass. Parts of a reading are short enough already (300 characters);
    /// this only splits a rare long one, at a pause or a space, never inside a word.
    static func passes(_ sounds: String, limit: Int = 500) -> [String] {
        var rest = Substring(sounds.trimmingCharacters(in: .whitespaces))
        var out: [String] = []
        while rest.count > limit {
            let window = rest.prefix(limit)
            let cut = window.lastIndex(where: { ".!?;:,".contains($0) }).map { rest.index(after: $0) }
                ?? window.lastIndex(of: " ")
                ?? window.endIndex
            let piece = rest[..<cut].trimmingCharacters(in: .whitespaces)
            if !piece.isEmpty { out.append(piece) }
            rest = rest[cut...].drop { $0 == " " }
        }
        let last = rest.trimmingCharacters(in: .whitespaces)
        if !last.isEmpty { out.append(last) }
        return out
    }

    /// tokens.txt: one sound and its number per line ("ˈ 156"); the space sound's line starts with a space.
    static func readSymbols(_ url: URL) -> Set<Character> {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var out = Set<Character>()
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let space = line.lastIndex(of: " "), Int(line[line.index(after: space)...]) != nil else { continue }
            let symbol = line[..<space]
            if symbol.count == 1, let c = symbol.first { out.insert(c) } else if symbol.isEmpty { out.insert(" ") }
        }
        return out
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
