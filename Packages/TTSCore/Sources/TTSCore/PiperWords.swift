import Foundation

// MARK: - Unknown words for imported Piper voices
//
// sherpa-onnx 2.x reads English through a word list (lexicon) and silently skips any word that isn't in it:
// "My friend Zendaya posted a TikTok" came out as "My friend posted a". Before each reading the app:
// 1. rewrites what it can with words the list already has: "TikTok" → "Tik Tok", "MrBeast" → "Mr Beast",
//    short all-caps words → letters ("GPU" → "G P U");
// 2. asks Kokoro's word guesser (its 180k-word dictionary + small neural model, already in the app) for the
//    rest, turns Kokoro's sound symbols into the ones Piper voices use, and adds them to the voice's word list.
// Tested end to end with real Piper voices (tools/importlab in the build notes).

public enum PiperWords {
    /// The words a lexicon has, lowercased ("word || sounds" per line).
    public static func lexiconWords(_ lexicon: String) -> Set<String> {
        var words = Set<String>()
        words.reserveCapacity(140_000)
        for line in lexicon.split(separator: "\n") {
            guard let bar = line.range(of: " ||") else { continue }
            words.insert(line[..<bar.lowerBound].lowercased())
        }
        return words
    }

    /// Rewrites unknown words with known pieces and lists the words still unknown (lowercased, once each),
    /// for the guesser. `known` gets lowercased words.
    public static func respell(_ text: String, known: (String) -> Bool) -> (text: String, unknown: [String]) {
        var out = ""
        out.reserveCapacity(text.count + 16)
        var unknown: [String] = []
        var seen = Set<String>()
        func note(_ word: String) {
            let lower = word.lowercased()
            if seen.insert(lower).inserted { unknown.append(lower) }
        }
        /// One word or camel-case part.
        func fix(_ word: String) -> String {
            if known(word.lowercased()) { return word }
            let letters = word.filter(\.isLetter)
            if letters.count >= 2, letters.count <= 5, letters.allSatisfy(\.isUppercase) {
                return letters.map(String.init).joined(separator: " ") // "GPU" → "G P U"
            }
            note(word)
            return word
        }

        var i = text.startIndex
        while i < text.endIndex {
            guard text[i].isLetter else { out.append(text[i]); i = text.index(after: i); continue }
            // "p.m." and "U.S.A." are letters to spell, not one-letter sentences.
            if let end = MisakiG2P.dottedInitials(in: text, from: i) {
                out += text[i..<end].filter(\.isLetter).map(String.init).joined(separator: " ")
                i = end
                continue
            }
            var j = i
            while j < text.endIndex, text[j].isLetter || (text[j] == "'" && text.index(after: j) < text.endIndex
                                                           && text[text.index(after: j)].isLetter) {
                j = text.index(after: j)
            }
            let word = String(text[i..<j])
            if known(word.lowercased()) {
                out += word
            } else {
                let parts = camelParts(word)
                out += parts.count > 1 ? parts.map(fix).joined(separator: " ") : fix(word)
            }
            i = j
        }
        return (out, unknown)
    }

    /// "TikTok" → ["Tik", "Tok"], "MrBeast" → ["Mr", "Beast"], "ChatGPT" → ["Chat", "GPT"],
    /// "GPTModel" → ["GPT", "Model"], "iPhone" → ["i", "Phone"]. Apostrophes stay with their part.
    static func camelParts(_ word: String) -> [String] {
        let chars = Array(word)
        var parts: [String] = []
        var current = ""
        for (k, c) in chars.enumerated() {
            if !current.isEmpty, c.isUppercase {
                let prev = chars[k - 1]
                let next: Character? = k + 1 < chars.count ? chars[k + 1] : nil
                // lower→Upper ("tT"), or the last capital of a run that starts a word ("GPTModel": "T|M").
                if prev.isLowercase || (prev.isUppercase && (next?.isLowercase ?? false)) {
                    parts.append(current)
                    current = ""
                }
            }
            current.append(c)
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    /// Kokoro's sounds ("misaki" symbols, e.g. "zɛndˈAə") → a Piper lexicon entry's sounds in the
    /// shared English lexicon's style ("z ɛ n dˈ e ɪ ə"). Nil when nothing usable is left.
    public static func lexiconPhones(fromKokoro kokoro: String) -> String? {
        let chars = Array(kokoro)
        var phones: [String] = []
        var k = 0
        func emit(_ symbols: String...) { phones.append(contentsOf: symbols) }
        while k < chars.count {
            let c = chars[k]
            let next: Character? = k + 1 < chars.count ? chars[k + 1] : nil
            k += 1
            switch c {
            case "ə" where next == "ɹ": emit("ɚ"); k += 1
            case "ɜ" where next == "ɹ": emit("ɜ", "ː"); k += 1
            case "ɔ" where next == "ɹ": emit("o", "ː", "ɹ"); k += 1
            case "ɜ": emit("ɜ", "ː")
            case "ɑ": emit("ɑ", "ː")
            case "ɔ": emit("ɔ", "ː")
            case "i" where next == nil: emit("i") // "happy" ends in a short i, as in the lexicon
            case "i": emit("i", "ː")
            case "u": emit("u", "ː")
            case "A": emit("e", "ɪ")
            case "I": emit("a", "ɪ")
            case "W": emit("a", "ʊ")
            case "Y": emit("ɔ", "ɪ")
            case "O": emit("o", "ʊ")
            case "Q": emit("ə", "ʊ")
            case "ᵊ": emit("ə")
            case "ʧ": emit("t", "ʃ")
            case "ʤ": emit("d", "ʒ")
            case "T": emit("t")
            case "ɡ", "g": emit("ɡ")
            case "ˈ", "ˌ", "ː": emit(String(c))
            default:
                if piperSymbols.contains(c) { emit(String(c)) }
            }
        }
        // Lexicon style: one sound per piece, with stress and length marks on the piece before them
        // ("jˈ ɛ s"); a stress mark that starts the word is its own piece ("ˈ a ɪ").
        var pieces: [String] = []
        for p in phones {
            if ["ˈ", "ˌ", "ː"].contains(p), let last = pieces.last, !["ˈ", "ˌ"].contains(last) {
                pieces[pieces.count - 1] = last + p
            } else {
                pieces.append(p)
            }
        }
        guard pieces.contains(where: { $0.contains(where: { !"ˈˌː".contains($0) }) }) else { return nil }
        return pieces.joined(separator: " ")
    }

    /// One lexicon line ("zendaya || z ɛ n dˈ e ɪ ə"), or nil.
    public static func lexiconLine(word: String, kokoro: String) -> String? {
        let key = word.lowercased()
        // One plain word per line: letters, apostrophes and hyphens only (no spaces, line breaks or "|").
        guard !key.isEmpty, key.count <= 64, key.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "-" }),
              let phones = lexiconPhones(fromKokoro: kokoro) else { return nil }
        return "\(key) || \(phones)"
    }

    /// Sounds English Piper voices have (espeak-ng's English set).
    static let piperSymbols: Set<Character> = Set("bdfhjklmnprstvwzæðŋɐɑɒɔəɚɛɜɡɪɹɾʃʊʌʒʔθᵻeaoiu")
}
