import Foundation
import NaturalLanguage
import TTSCore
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
    /// Kokoro's own way of reading English (misaki), for whole passages. Only the accent used last is kept in memory.
    private var misaki: MisakiG2P?
    private var misakiAccent: Bool?

    /// Kokoro's model folder (bundled, or downloaded in builds without the bundled copy).
    func setKokoroDirectory(_ url: URL?) {
        lock.withLock {
            guard directory != url else { return }
            directory = url
            failed = false
            #if canImport(KokoroTTS)
            phonemizer = nil
            #endif
            misaki = nil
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
        let misaki = loadMisaki()
        for word in words {
            // Everyday names have a checked entry; the rest are guessed.
            if let sounds = misaki?.extraWord(word) { out[word] = sounds; continue }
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
    /// `british`: for Kokoro's British voices, which learned British sounds.
    func phonemes(for text: String, british: Bool = false) -> String? {
        #if canImport(KokoroTTS)
        lock.lock()
        defer { lock.unlock() }
        guard let phonemizer = loadIfNeeded() else { return nil }
        guard let misaki = loadMisaki(british: british) else { return nil }
        let symbols = self.symbols
        let sounds = misaki.phonemize(text, tags: Self.tags(for: text)) { word in
            // Words the dictionaries can't build: the small neural guesser.
            let s = phonemizer.tokenize(word).compactMap { symbols[$0] }.joined().trimmingCharacters(in: .whitespaces)
            return s.isEmpty ? nil : s
        }
        return sounds.isEmpty ? nil : sounds
        #else
        return nil
        #endif
    }

    /// Everyday names and words Kokoro's dictionaries lack (scripts/make_extra_words.py).
    static func extraWords() -> Data? {
        Bundle.main.url(forResource: "extra_words", withExtension: "json", subdirectory: "Words").flatMap { try? Data(contentsOf: $0) }
    }

    /// Penn-style word classes for MisakiG2P's tokens, from Apple's tagger ("Noun" → NN, "Pronoun" → PRP...).
    static func tags(for text: String) -> [String?] {
        let tokens = MisakiG2P.tokenize(text)
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        var byStart: [String.Index: String] = [:]
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass,
                             options: [.omitWhitespace]) { tag, range in
            if let tag, byStart[range.lowerBound] == nil { byStart[range.lowerBound] = tag.rawValue }
            return true
        }
        return tokens.enumerated().map { index, token in
            guard let tag = byStart[token.range.lowerBound] else { return nil }
            switch tag {
            case "Noun":
                // A capitalized noun inside a sentence is a name, as misaki's tagger would say.
                let afterSentence = index == 0 || [".", "!", "?", "“", "\""].contains(tokens[index - 1].text)
                return token.text.first?.isUppercase == true && !afterSentence ? "NNP" : "NN"
            case "Verb":
                // "used to": the past form ("jˈust"), as misaki reads it.
                return token.text.lowercased() == "used" ? "VBD" : "VB"
            case "Adjective": return "JJ"
            case "Adverb": return "RB"
            case "Pronoun": return "PRP"
            case "Determiner": return "DT"
            case "Preposition": return "IN"
            case "Conjunction": return "CC"
            case "Particle": return "RP"
            case "Number": return "CD"
            case "Interjection": return "UH"
            default: return nil
            }
        }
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

    /// Call with the lock held.
    private func loadMisaki(british: Bool = false) -> MisakiG2P? {
        if let misaki, misakiAccent == british { return misaki }
        guard let dir = directory else { return nil }
        let accent = british ? "gb" : "us"
        guard let gold = try? Data(contentsOf: dir.appendingPathComponent("\(accent)_gold.json")),
              let silver = try? Data(contentsOf: dir.appendingPathComponent("\(accent)_silver.json")),
              let loaded = try? MisakiG2P(goldJSON: gold, silverJSON: silver, extrasJSON: Self.extraWords(), british: british)
        else { return british ? loadMisaki() : nil } // American sounds rather than none
        misaki = loaded
        misakiAccent = british
        return loaded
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
