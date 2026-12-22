// Imported Piper voices (Pro), run by sherpa-onnx (Apache-2.0, github.com/k2-fsa/sherpa-onnx, Swift package
// product "sherpa-onnx"). Compiled only when that package is in the project (project.yml).
// sherpa-onnx 2.x has no espeak-ng (GPL): English text is turned into sounds with a lexicon (AppPaths.sharedLexicon,
// or the voice's own lexicon.txt when it uses sound pairs). See docs/IMPORTING.md.
#if canImport(SherpaOnnx)
import Foundation
import SherpaOnnx
#if canImport(SherpaOnnxC)
import SherpaOnnxC // the C types behind the Swift wrapper
#endif
import TTSCore

final class PiperEngine: SpeechEngine, @unchecked Sendable {
    /// Imported models have no ModelID of their own; records use `importedName` for display.
    let model: ModelID = .kokoro
    var engineID: String { "piper" }
    private(set) var sampleRate = 22_050
    let maxChunkCharacters = 400
    let defaultVoiceID = "0"

    private var tts: SherpaOnnxOfflineTtsWrapper?
    private(set) var voices: [VoiceOption] = []
    private(set) var loadedVariant: ModelVariant?

    // For learning words the voice's word list lacks (prepareText).
    private var modelURL: URL?
    private var tokensURL: URL?
    private var lexiconURL: URL?
    /// Words in the lexicon, lowercased. Built on load.
    private var knownWords = Set<String>()
    /// This voice's sound pairs, when it uses its own lexicon (PiperConversion.pairs).
    private var pairs: [String: String] = [:]

    var isLoaded: Bool { tts != nil }

    /// `directory` is the import's folder; its manifest names the files.
    func load(_ variant: ModelVariant, from directory: URL, progress: @escaping @Sendable (Double, String) -> Void) async throws {
        if loadedVariant == variant, tts != nil { return }
        unload()
        let manifest = try JSONDecoder().decode(ImportedModel.self,
                                                from: Data(contentsOf: directory.appendingPathComponent("manifest.json")))
        guard let modelFile = manifest.modelFile, let tokensFile = manifest.tokensFile else { throw EngineError.missingFiles }
        let lexicon = manifest.lexiconFile.map { directory.appendingPathComponent($0) } ?? AppPaths.sharedLexicon
        for url in [directory.appendingPathComponent(modelFile), directory.appendingPathComponent(tokensFile), lexicon]
        where !FileManager.default.fileExists(atPath: url.path) {
            throw EngineError.missingFiles
        }
        progress(0.2, "Loading voice…")
        // sherpa-onnx ends the app on files it can't use, so they're checked first (also voices added by older versions).
        do {
            try PiperFileCheck.prepare(model: directory.appendingPathComponent(modelFile),
                                       tokens: directory.appendingPathComponent(tokensFile))
        } catch { throw EngineError.damagedVoice }
        modelURL = directory.appendingPathComponent(modelFile)
        tokensURL = directory.appendingPathComponent(tokensFile)
        lexiconURL = lexicon
        knownWords = PiperWords.lexiconWords((try? String(contentsOf: lexicon, encoding: .utf8)) ?? "")
        pairs = [:]
        if manifest.lexiconFile != nil, let config = Self.configFile(in: directory),
           let info = try? PiperConfig(json: Data(contentsOf: config)) {
            pairs = PiperConversion.pairs(info)
        }
        let wrapper = try makeWrapper()
        tts = wrapper
        sampleRate = Int(wrapper.sampleRate)
        let count = min(max(1, Int(wrapper.numSpeakers)), PiperFileCheck.speakerCounts.upperBound)
        voices = (0..<count).map { VoiceOption(id: String($0), name: count == 1 ? manifest.name : "Speaker \($0 + 1)",
                                                detail: count == 1 ? "" : manifest.name, group: manifest.name) }
        loadedVariant = variant
        progress(1, "Ready")
    }

    func unload() {
        tts = nil
        voices = []
        loadedVariant = nil
        knownWords = []
    }

    private func makeWrapper() throws -> SherpaOnnxOfflineTtsWrapper {
        guard let modelURL, let tokensURL, let lexiconURL else { throw EngineError.missingFiles }
        let vits = sherpaOnnxOfflineTtsVitsModelConfig(model: modelURL.path, lexicon: lexiconURL.path, tokens: tokensURL.path)
        let threads = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount - 2))
        let modelConfig = sherpaOnnxOfflineTtsModelConfig(vits: vits, numThreads: threads)
        // silenceScale 1 keeps the voice's own pauses (the default cuts them to a fifth).
        var config = sherpaOnnxOfflineTtsConfig(model: modelConfig, silenceScale: 1)
        let wrapper = SherpaOnnxOfflineTtsWrapper(config: &config)
        guard wrapper.tts != nil else { throw EngineError.missingFiles }
        return wrapper
    }

    /// The voice's settings file (.onnx.json, or config.json for some repos), if kept.
    private static func configFile(in directory: URL) -> URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let name = names.first { $0.hasSuffix(".onnx.json") } ?? names.first { $0 == "config.json" }
        return name.map { directory.appendingPathComponent($0) }
    }

    /// sherpa-onnx skips words its word list doesn't have. Before a reading: respell what can be made of known
    /// words ("TikTok" → "Tik Tok", "GPU" → "G P U"), have Kokoro's guesser say the rest, add those to this
    /// voice's word list and reload the voice once (under a second). See PiperWords.
    func prepareText(_ text: String) async -> String {
        // Off the caller's actor: the first guess loads Kokoro's dictionaries, and the voice may reload.
        await Task.detached(priority: .userInitiated) { self.learnWords(in: text) }.value
    }

    private func learnWords(in text: String) -> String {
        guard tts != nil, let lexiconURL, !knownWords.isEmpty else { return text }
        let known = knownWords
        let (respelled, unknown) = PiperWords.respell(text, known: { known.contains($0) })
        guard !unknown.isEmpty else { return respelled }
        let guesses = WordGuesser.shared.guess(Array(unknown.prefix(500)))
        var lines = ""
        var added: [String] = []
        for word in unknown {
            guard let sounds = guesses[word], let line = PiperWords.lexiconLine(word: word, kokoro: sounds) else { continue }
            lines += PiperConversion.lexiconLine(Substring(line), pairs: pairs) + "\n"
            added.append(word)
        }
        guard !added.isEmpty else { return respelled }
        // Stop growing the word list past 20 MB, so pasting endless made-up words can't make the voice slow to load.
        let size = (try? lexiconURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size < 20_000_000 else { return respelled }
        do {
            let handle = try FileHandle(forWritingTo: lexiconURL)
            defer { try? handle.close() }
            // The downloaded lexicon may not end with a newline.
            let end = try handle.seekToEnd()
            if end > 0 {
                try handle.seek(toOffset: end - 1)
                if try handle.read(upToCount: 1) != Data("\n".utf8) { try handle.write(contentsOf: Data("\n".utf8)) }
                try handle.seekToEnd()
            }
            try handle.write(contentsOf: Data(lines.utf8))
            knownWords.formUnion(added)
            tts = try makeWrapper() // sherpa-onnx reads the word list when the voice loads
        } catch {
            // Keep going with the voice as it was: those words are skipped, as before.
        }
        return respelled
    }

    func synthesize(_ text: String, voice: String, speed: Float) throws -> [Float] {
        guard let tts else { throw EngineError.notLoaded }
        let speaker = min(max(0, Int(voice) ?? 0), max(0, Int(tts.numSpeakers) - 1))
        let config = SherpaOnnxGenerationConfigSwift(silenceScale: 1, speed: speed, sid: speaker)
        let samples = tts.generateWithConfig(text: text, config: config, callback: nil, arg: nil).samples
        if samples.isEmpty, text.contains(where: \.isLetter) { throw EngineError.generationFailed }
        return VoiceMastering.master(samples, sampleRate: sampleRate)
    }
}
#endif
