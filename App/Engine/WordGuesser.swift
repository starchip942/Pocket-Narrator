import Foundation
#if canImport(KokoroTTS)
import KokoroTTS
#endif

/// Says how to pronounce words an imported Piper voice's word list doesn't have (names, brands, new words),
/// using Kokoro's word guesser: its 180k-word dictionary, then a small neural model (1.5 MB, CPU) for the rest.
/// Kokoro's files are already in the app, so this needs no download. The answer is in Kokoro's sound symbols;
/// `PiperWords.lexiconLine` turns it into the voice's. Without Kokoro (Swift Playgrounds copy) it guesses
/// nothing, and unknown words are only respelled where possible.
final class WordGuesser: @unchecked Sendable {
    static let shared = WordGuesser()

    private let lock = NSLock()
    private var directory: URL?
    private var failed = false
    #if canImport(KokoroTTS)
    private var phonemizer: KokoroPhonemizer?
    private var symbols: [Int: String] = [:]
    #endif

    /// Kokoro's model folder (bundled, or downloaded in builds without the bundled copy).
    func setKokoroDirectory(_ url: URL?) {
        lock.withLock {
            guard directory != url else { return }
            directory = url
            failed = false
            #if canImport(KokoroTTS)
            phonemizer = nil
            #endif
        }
    }

    /// Kokoro sounds per word ("zendaya" → "zɛndˈAə"). Words it can't guess are left out. Call off the main thread:
    /// the first call loads the dictionaries (about a second).
    func guess(_ words: [String]) -> [String: String] {
        #if canImport(KokoroTTS)
        lock.lock()
        defer { lock.unlock() }
        guard let phonemizer = loadIfNeeded() else { return [:] }
        var out: [String: String] = [:]
        for word in words {
            // IDs back to symbols; 0 is the start/end marker, " " separates words.
            let sounds = phonemizer.tokenize(word).compactMap { symbols[$0] }.joined()
                .trimmingCharacters(in: .whitespaces)
            if !sounds.isEmpty { out[word] = sounds }
        }
        return out
        #else
        return [:]
        #endif
    }

    /// Kokoro's sounds for a whole passage, punctuation included ("həlˈO, wˈɜɹld."), or nil when the guesser
    /// can't load. Kokoro reads these directly, so its dictionary and neural guesser decide every word.
    func phonemes(for text: String) -> String? {
        #if canImport(KokoroTTS)
        lock.lock()
        defer { lock.unlock() }
        guard let phonemizer = loadIfNeeded() else { return nil }
        let sounds = phonemizer.tokenize(text, maxLength: .max, language: "en").compactMap { symbols[$0] }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return sounds.isEmpty ? nil : sounds
        #else
        return nil
        #endif
    }

    /// Loads the dictionaries and guesser now (about a second), so the first reading doesn't wait for them.
    @discardableResult
    func warmUp() -> Bool {
        #if canImport(KokoroTTS)
        lock.lock()
        defer { lock.unlock() }
        return loadIfNeeded() != nil
        #else
        return false
        #endif
    }

    #if canImport(KokoroTTS)
    private func loadIfNeeded() -> KokoroPhonemizer? {
        if let phonemizer { return phonemizer }
        guard !failed, let dir = directory else { return nil }
        do {
            let vocabURL = dir.appendingPathComponent("vocab_index.json")
            let p = try KokoroPhonemizer.loadVocab(from: vocabURL)
            try p.loadDictionaries(from: dir)
            try p.loadG2PModels(encoderURL: dir.appendingPathComponent("G2PEncoder.mlmodelc", isDirectory: true),
                                decoderURL: dir.appendingPathComponent("G2PDecoder.mlmodelc", isDirectory: true),
                                vocabURL: dir.appendingPathComponent("g2p_vocab.json"))
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: vocabURL)) as? [String: Any]
            let vocab = (json?["vocab"] as? [String: Int]) ?? (json as? [String: Int]) ?? [:]
            symbols = Dictionary(vocab.map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            symbols[0] = nil
            phonemizer = p
            return p
        } catch {
            failed = true
            return nil
        }
    }
    #endif
}
