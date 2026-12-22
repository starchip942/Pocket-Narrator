import Foundation

/// English text → Kokoro's sounds, the way Kokoro's own G2P (hexgrad/misaki, Apache-2.0) does it: the misaki
/// dictionaries (us_gold / us_silver), its rules for small words that change with the next word ("the apple" is
/// "ði", "the box" is "ðə"; "to", "a", "an", "I", "in"), its -s/-ed/-ing endings, capital-letter stress, spelled-out
/// initials, and its stress balancing inside hyphenated words. Ported from misaki/en.py so Kokoro hears the same
/// input it was trained on. Words the dictionaries can't build go to `fallback` (a neural guesser in the app).
///
/// Kokoro's British voices learned British sounds, so they get misaki's British dictionaries (gb_gold / gb_silver) and
/// endings: "hot" is "hˈɒt", "car" is "kˈɑː". See BritishSounds for the words that only have American ones.
///
/// Word classes (part of speech) come from the caller as Penn-style tags ("NN", "VB", "DT", "PRP", "IN"...), or nil.
public final class MisakiG2P: @unchecked Sendable {
    public enum Entry: Sendable {
        case simple(String)
        case byTag([String: String?]) // "DEFAULT", "NOUN", "VERB", "VBD", "None"...
    }

    public struct Token: Equatable, Sendable {
        public let text: String
        public let range: Range<String.Index>
        /// True when whitespace follows the token.
        public let spaceAfter: Bool
        public let isPunctuation: Bool
    }

    private let golds: [String: Entry]
    private let silvers: [String: Entry]
    /// Everyday names and words the two dictionaries leave out ("kevin", "iphone"), in lowercase
    /// (Resources/Words/extra_words.json, made by scripts/make_extra_words.py).
    private let extras: [String: String]
    public let british: Bool

    public init(gold: [String: Entry], silver: [String: Entry], extras: [String: String] = [:], british: Bool = false) {
        self.extras = extras
        self.british = british
        golds = Self.grow(gold)
        silvers = Self.grow(silver)
    }

    /// Loads us_gold.json / us_silver.json, or the gb_ ones with `british` (misaki's format).
    public convenience init(goldJSON: Data, silverJSON: Data, extrasJSON: Data? = nil, british: Bool = false) throws {
        let extras = try extrasJSON.map { try JSONSerialization.jsonObject(with: $0) as? [String: String] ?? [:] }
        self.init(gold: try Self.parse(goldJSON), silver: try Self.parse(silverJSON), extras: extras ?? [:], british: british)
    }

    public static func parse(_ data: Data) throws -> [String: Entry] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: Entry] = [:]
        out.reserveCapacity(json.count)
        for (key, value) in json {
            if let s = value as? String {
                out[key] = .simple(s)
            } else if let map = value as? [String: Any] {
                var tags: [String: String?] = [:]
                for (tag, v) in map { tags[tag] = v as? String }
                if tags["DEFAULT"] != nil { out[key] = .byTag(tags) }
            }
        }
        return out
    }

    /// misaki's grow_dictionary: "apple" also answers for "Apple", and "Paris" for "paris".
    static func grow(_ d: [String: Entry]) -> [String: Entry] {
        var out = d
        for (k, v) in d where k.count >= 2 {
            let lower = k.lowercased()
            let cap = k.prefix(1).uppercased() + k.dropFirst().lowercased()
            if k == lower {
                if k != cap, out[cap] == nil { out[cap] = v }
            } else if k == cap, out[lower] == nil {
                out[lower] = v
            }
        }
        return out
    }

    // MARK: - Public

    /// Splits text the way `phonemize` reads it. Use the ranges to tag words.
    public static func tokenize(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var i = text.startIndex
        func isWordChar(_ c: Character) -> Bool { c.isLetter || c.isNumber }
        while i < text.endIndex {
            let c = text[i]
            if c.isWhitespace { i = text.index(after: i); continue }
            var j = text.index(after: i)
            var punct = false
            if let end = dottedInitials(in: text, from: i) {
                j = end
            } else if isWordChar(c) {
                // Letters and digits, with apostrophes or hyphens inside ("don't", "well-known", "o'clock").
                while j < text.endIndex {
                    let d = text[j]
                    if isWordChar(d) { j = text.index(after: j); continue }
                    if "'’-".contains(d) {
                        let k = text.index(after: j)
                        if k < text.endIndex, isWordChar(text[k]) { j = text.index(after: k); continue }
                        // A trailing apostrophe on a plural ("dogs'") stays with the word.
                        if d != "-", text[text.index(before: j)] == "s", k == text.endIndex || !isWordChar(text[k]) {
                            j = k
                        }
                    }
                    break
                }
            } else {
                punct = true
                // Runs of the same mark stay together ("...", "--").
                while j < text.endIndex, text[j] == c { j = text.index(after: j) }
            }
            let spaceAfter = j < text.endIndex && text[j].isWhitespace
            tokens.append(Token(text: String(text[i..<j]), range: i..<j, spaceAfter: spaceAfter, isPunctuation: punct))
            i = j
        }
        return tokens
    }

    /// "U.S.A.", "a.m.", "J.R.R.": one word to spell, not letters with full stops between them. The last dot is left
    /// as a full stop when a sentence seems to end there. Nil when there are no initials at `start`.
    static func dottedInitials(in text: String, from start: String.Index) -> String.Index? {
        var i = start, letters = 0
        var last: Character = " "
        while i < text.endIndex, text[i].isLetter {
            let dot = text.index(after: i)
            last = text[i]
            letters += 1
            guard dot < text.endIndex, text[dot] == "." else {
                // "U.S" without a last dot; anything longer after a dot ("e.com") isn't initials.
                return letters >= 2 && (dot == text.endIndex || !(text[dot].isLetter || text[dot].isNumber)) ? dot : nil
            }
            i = text.index(after: dot)
        }
        guard letters >= 2, i == text.endIndex || !text[i].isNumber else { return nil }
        let withoutDot = text.index(before: i)
        // What follows decides: "p.m. Then" ends a sentence, "9 a.m. sharp" and "U.S. Army" don't.
        guard let next = text[i...].first(where: { !$0.isWhitespace }), !text[i...].prefix(while: \.isWhitespace).contains(where: \.isNewline)
        else { return withoutDot }
        return last.isLowercase && next.isUppercase && !goesOn(text[i...]) ? withoutDot : i
    }

    /// "9 a.m. EST", "5 p.m. Monday", "3 p.m. Eastern": a capital that doesn't start a sentence.
    static func goesOn(_ rest: Substring) -> Bool {
        let next = String(rest.drop(while: \.isWhitespace).prefix { $0.isLetter || $0 == "." })
        if next.count >= 2, next == next.uppercased() { return true }
        return ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday", "Eastern", "Pacific", "Central", "Mountain",
                "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
            .contains(next.trimmingCharacters(in: ["."]))
    }

    /// Kokoro sounds for `text`. `tags` gives a Penn tag per token from `tokenize` (or nil for none).
    /// `fallback` guesses a word the dictionaries can't build (lowercase in, Kokoro sounds out).
    public func phonemize(_ text: String, tags: [String?]? = nil, fallback: ((String) -> String?)? = nil) -> String {
        let (tokens, sounds) = tokenSounds(text, tags: tags, fallback: fallback)
        return Self.join(tokens.indices, tokens, sounds)
    }

    /// A word in capitals that is a normal word ("STOP", "NEVER"), not initials or a name in capitals ("NASA", "FBI").
    public func isShouting(_ word: String) -> Bool {
        let w = word.replacingOccurrences(of: "’", with: "'")
        guard w.count >= 2, w.contains(where: \.isLetter), w == w.uppercased(), w != w.lowercased() else { return false }
        if golds[w] != nil { return false }
        let lower = w.lowercased()
        return golds[lower] != nil || silvers[lower] != nil
    }

    static func join(_ range: Range<Int>, _ tokens: [Token], _ sounds: [String]) -> String {
        var out = ""
        for index in range {
            // A sign that isn't spoken ("and/or", "3–7") still separates the words around it.
            if sounds[index].isEmpty, !tokens[index].spaceAfter {
                if tokens[index].isPunctuation, index > range.lowerBound, !tokens[index - 1].isPunctuation,
                   index + 1 < range.upperBound, !tokens[index + 1].isPunctuation, !out.isEmpty, out.last != " " { out += " " }
                continue
            }
            out += sounds[index]
            if tokens[index].spaceAfter, !out.isEmpty, out.last != " " { out += " " }
        }
        // misaki (Kokoro v1.0): flap T and glottal stop t.
        return out.replacingOccurrences(of: "ɾ", with: "T").replacingOccurrences(of: "ʔ", with: "t")
            .trimmingCharacters(in: .whitespaces)
    }

    func tokenSounds(_ text: String, tags: [String?]?, fallback: ((String) -> String?)?) -> ([Token], [String]) {
        let tokens = Self.tokenize(text)
        var sounds = [String](repeating: "", count: tokens.count)
        var ctx = Context()
        // The guesser is American too.
        let fallback = british ? fallback.map { guess in { guess($0).map(BritishSounds.from) } } : fallback
        for index in tokens.indices.reversed() {
            let token = tokens[index]
            var ps: String?
            if token.isPunctuation, token.text == "\"" {
                // Straight quotes become curly ones, as misaki's tagger reads them: opening after a space or at the start.
                ps = index == 0 || tokens[index - 1].spaceAfter ? "“" : "”"
            } else if token.isPunctuation {
                ps = Self.punctuation(token.text, spacedBothSides: index > 0 && tokens[index - 1].spaceAfter && token.spaceAfter)
            } else {
                let tag = refined(tags.flatMap { index < $0.count ? $0[index] : nil }, at: index, in: tokens)
                ps = homograph(at: index, in: tokens).map { british ? BritishSounds.from($0) : $0 } ?? word(token.text, tag: tag, ctx: ctx, fallback: fallback)
            }
            sounds[index] = ps ?? ""
            ctx = Self.nextContext(ctx, ps: ps, text: token.text)
        }
        return (tokens, sounds)
    }

    // MARK: - Words

    struct Context {
        var futureVowel: Bool? = nil
        var futureTo = false
    }

    static let vowels = Set("AIOQWYaiuæɑɒɔəɛɜɪʊʌᵻ")
    static let consonants = Set("bdfhjklmnpstvwzðŋɡɹɾʃʒʤʧθ")
    static let puncts = Set(";:,.!?—…\"“”")
    static let nonQuotePuncts = Set(";:,.!?—…")
    static let diphthongs = Set("AIOQWYʤʧ")
    static let primary: Character = "ˈ"
    static let secondary: Character = "ˌ"
    static let lexiconChars = Set("'-abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
    static let usTaus = Set("AIOWYiuæɑəɛɪɹʊʌ")

    static func punctuation(_ text: String, spacedBothSides: Bool) -> String? {
        if text == "-" || text == "–" || text == "--" { return spacedBothSides ? "—" : nil }
        if text == "(" || text == ")" { return text }
        let kept = text.filter { puncts.contains($0) }
        return kept.isEmpty ? nil : String(kept.prefix(3))
    }

    static func nextContext(_ ctx: Context, ps: String?, text: String) -> Context {
        var vowel = ctx.futureVowel
        if let ps, !ps.isEmpty {
            for c in ps where vowels.contains(c) || consonants.contains(c) || nonQuotePuncts.contains(c) {
                vowel = nonQuotePuncts.contains(c) ? nil : vowels.contains(c)
                break
            }
        }
        return Context(futureVowel: vowel, futureTo: text == "to" || text == "To" || text == "TO")
    }

    func word(_ raw: String, tag: String?, ctx: Context, fallback: ((String) -> String?)?) -> String? {
        let text = raw.replacingOccurrences(of: "’", with: "'").precomposedStringWithCompatibilityMapping
        if let ps = extraCapitals(text) { return ps }
        if let ps = lexiconWord(text, tag: tag, ctx: ctx) { return ps }
        if let ps = extraWord(text) { return ps }
        // "naïveté", "Zoë": without the accents the dictionaries may know it.
        let plain = text.folding(options: .diacriticInsensitive, locale: nil)
        if plain != text, let ps = lexiconWord(plain, tag: tag, ctx: ctx) ?? extraWord(plain) { return ps }
        // Hyphenated: read each part, then soften stress the way misaki does inside one word.
        if text.contains("-") {
            let parts = text.split(separator: "-").map(String.init)
            var pieces: [(text: String, ps: String)] = []
            var piecesCtx = ctx
            for part in parts.reversed() {
                guard let ps = lexiconWord(part, tag: tag, ctx: piecesCtx) ?? extraWord(part) ?? fallback?(part.lowercased()) else { continue }
                pieces.insert((part, ps), at: 0)
                piecesCtx = Self.nextContext(piecesCtx, ps: ps, text: part)
            }
            guard !pieces.isEmpty else { return nil }
            return Self.balance(pieces).joined()
        }
        if let guess = fallback?(text.lowercased()), !guess.isEmpty {
            let stress = Self.capStress(text)
            return Self.applyStress(guess, stress)
        }
        return nil
    }

    /// A word from the extra list, also with "'s", "s'" or a plural "s" ("Kevin's", "iPhones").
    public func extraWord(_ word: String) -> String? {
        let w = word.lowercased()
        if let ps = extra(w) { return ps }
        if w.hasSuffix("'s") || w.hasSuffix("s'") { return plural(extra(String(w.dropLast(2)))) }
        if w.count > 3, w.hasSuffix("s") { return plural(extra(String(w.dropLast()))) }
        return nil
    }

    private func extra(_ word: String) -> String? { extras[word].map { british ? BritishSounds.from($0) : $0 } }

    /// "MICROSOFT", "JPEG": words written in capitals, which would otherwise be spelled letter by letter.
    /// Up to four letters are nearly always initials, apart from these.
    func extraCapitals(_ word: String) -> String? {
        guard word.count > 1, word == word.uppercased(), word != word.lowercased(), golds[word] == nil, golds[word.lowercased()] == nil,
              word.count > 4 || ["JPEG", "JPG", "GIF", "GIFS", "WAV", "ASAP", "SQL", "JSON", "SIRI", "NIKE", "SONY", "IKEA", "UBER", "EBAY",
                                 "PAUL", "RYAN", "MATT", "LOL", "OK", "WIFI", "MEME", "LEGO"].contains(word) else { return nil }
        return extraWord(word)
    }

    static func capStress(_ word: String) -> Double? {
        word == word.lowercased() ? nil : (word == word.uppercased() ? 2 : 0.5)
    }

    /// misaki's Lexicon.__call__ / get_word.
    func lexiconWord(_ input: String, tag: String?, ctx: Context) -> String? {
        var word = input
        let stress = Self.capStress(word)
        if let special = specialCase(word, tag: tag, stress: stress, ctx: ctx) { return special }
        let wl = word.lowercased()
        if word.count > 1, word.replacingOccurrences(of: "'", with: "").allSatisfy(\.isLetter), word != wl,
           tag != "NNP" || word.count > 7, golds[word] == nil, silvers[word] == nil,
           word == word.uppercased() || word.dropFirst() == word.dropFirst().lowercased(),
           golds[wl] != nil || silvers[wl] != nil || stemS(wl, tag, stress, ctx) != nil
            || stemED(wl, tag, stress, ctx) != nil || stemING(wl, tag, stress, ctx) != nil {
            word = wl
        }
        if isKnown(word, tag) { return lookup(word, tag, stress, ctx) }
        if word.hasSuffix("s'"), isKnown(String(word.dropLast(2)) + "'s", tag) {
            return lookup(String(word.dropLast(2)) + "'s", tag, stress, ctx)
        }
        if word.hasSuffix("'"), isKnown(String(word.dropLast()), tag) {
            return lookup(String(word.dropLast()), tag, stress, ctx)
        }
        if let s = stemS(word, tag, stress, ctx) { return s }
        if let ed = stemED(word, tag, stress, ctx) { return ed }
        if let ing = stemING(word, tag, stress ?? 0.5, ctx) { return ing }
        return nil
    }

    /// Whether the dictionary gives `word` its own sounds for a word class ("record": NOUN and VERB).
    func hasReading(_ word: String, _ kind: String) -> Bool {
        if case .byTag(let m)? = golds[word] ?? golds[word.lowercased()] { return m[kind] != nil }
        return false
    }

    private func goldString(_ key: String, _ tag: String = "DEFAULT") -> String? {
        switch golds[key] {
        case .simple(let s)?: return s
        case .byTag(let m)?: return (m[tag] ?? nil) ?? (m["DEFAULT"] ?? nil)
        case nil: return nil
        }
    }

    func specialCase(_ word: String, tag: String?, stress: Double?, ctx: Context) -> String? {
        let t = tag ?? ""
        let symbols = ["%": "percent", "&": "and", "+": "plus", "@": "at"]
        if let name = symbols[word] { return lookup(name, nil, nil, ctx) }
        let core = word.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if core.contains("."), word.replacingOccurrences(of: ".", with: "").allSatisfy(\.isLetter),
           (word.split(separator: ".").map(\.count).max() ?? 0) < 3 {
            return nnp(word)
        }
        if ["by", "By", "BY"].contains(word), Self.parentTag(tag) == "ADV" { return "bˈI" }
        switch word {
        case "a", "A":
            // With no tag, "a" is almost always the article.
            return tag == nil || t == "DT" ? "ɐ" : "ˈA"
        case "am", "Am", "AM":
            if t.hasPrefix("NN") { return nnp(word) }
            if ctx.futureVowel == nil || word != "am" || (stress ?? 0) > 0 { return goldString("am") }
            return "ɐm"
        case "an", "An", "AN":
            if word == "AN", t.hasPrefix("NN") { return nnp(word) }
            return "ɐn"
        case "I" where tag == nil || t == "PRP":
            return "ˌI"
        case "to", "To":
            return ctx.futureVowel.map { $0 ? "tʊ" : "tə" } ?? goldString("to")
        case "TO" where t == "TO" || t == "IN":
            return ctx.futureVowel.map { $0 ? "tʊ" : "tə" } ?? goldString("to")
        case "in", "In":
            return (ctx.futureVowel == nil || (tag != nil && t != "IN") ? "ˈ" : "") + "ɪn"
        case "IN" where t != "NNP":
            return (ctx.futureVowel == nil || (tag != nil && t != "IN") ? "ˈ" : "") + "ɪn"
        case "the", "The":
            return ctx.futureVowel == true ? "ði" : "ðə"
        case "THE" where t == "DT":
            return ctx.futureVowel == true ? "ði" : "ðə"
        case "used", "Used", "USED":
            if t == "VBD" || t == "JJ", ctx.futureTo { return goldString("used", "VBD") }
            return goldString("used")
        default:
            return nil
        }
    }

    static func parentTag(_ tag: String?) -> String? {
        guard let tag else { return nil }
        if tag.hasPrefix("VB") { return "VERB" }
        if tag.hasPrefix("NN") { return "NOUN" }
        if tag.hasPrefix("ADV") || tag.hasPrefix("RB") { return "ADV" }
        if tag.hasPrefix("ADJ") || tag.hasPrefix("JJ") { return "ADJ" }
        return tag
    }

    func isKnown(_ word: String, _ tag: String?) -> Bool {
        if golds[word] != nil || silvers[word] != nil || ["%", "&", "+", "@"].contains(word) { return true }
        if !word.allSatisfy(\.isLetter) || !word.allSatisfy({ Self.lexiconChars.contains($0) }) { return false }
        if word.count == 1 { return true }
        if word == word.uppercased(), golds[word.lowercased()] != nil { return true }
        return word.dropFirst() == word.dropFirst().uppercased()
    }

    /// Spells initials and capitals letter by letter ("GPU" → "ʤˌipˌijˈu"), last letter stressed.
    func nnp(_ word: String) -> String? {
        var ps = ""
        for c in word where c.isLetter {
            guard let letter = goldString(String(c).uppercased()) else { return nil }
            ps += letter
        }
        ps = Self.applyStress(ps, 0)
        if let last = ps.lastIndex(of: Self.secondary) {
            ps.replaceSubrange(last...last, with: String(Self.primary))
        }
        return ps
    }

    func lookup(_ input: String, _ inputTag: String?, _ stress: Double?, _ ctx: Context?) -> String? {
        var word = input
        var tag = inputTag
        var isNNP = false
        if word == word.uppercased(), golds[word] == nil {
            word = word.lowercased()
            isNNP = tag == "NNP"
        }
        var entry = golds[word]
        if entry == nil, !isNNP { entry = silvers[word] }
        var ps: String?
        switch entry {
        case .simple(let s)?: ps = s
        case .byTag(let m)?:
            if let ctx, ctx.futureVowel == nil, m.keys.contains("None") {
                tag = "None"
            } else if tag == nil || m[tag!] == nil {
                tag = Self.parentTag(tag)
            }
            ps = tag.flatMap { m[$0] ?? nil } ?? (m["DEFAULT"] ?? nil)
        case nil: ps = nil
        }
        if ps == nil || (isNNP && !(ps!.contains(Self.primary))) {
            if let n = nnp(word) { return n }
        }
        return ps.map { Self.applyStress($0, stress) }
    }

    // MARK: Endings

    private func plural(_ stem: String?) -> String? {
        guard let stem, let last = stem.last else { return nil }
        if "ptkfθ".contains(last) { return stem + "s" }
        if "szʃʒʧʤ".contains(last) { return stem + (british ? "ɪz" : "ᵻz") }
        return stem + "z"
    }

    func stemS(_ word: String, _ tag: String?, _ stress: Double?, _ ctx: Context) -> String? {
        guard word.count >= 3, word.hasSuffix("s") else { return nil }
        let stem: String
        if !word.hasSuffix("ss"), isKnown(String(word.dropLast()), tag) {
            stem = String(word.dropLast())
        } else if word.hasSuffix("'s") || (word.count > 4 && word.hasSuffix("es") && !word.hasSuffix("ies")),
                  isKnown(String(word.dropLast(2)), tag) {
            stem = String(word.dropLast(2))
        } else if word.count > 4, word.hasSuffix("ies"), isKnown(String(word.dropLast(3)) + "y", tag) {
            stem = String(word.dropLast(3)) + "y"
        } else {
            return nil
        }
        return plural(lookup(stem, tag, stress, ctx))
    }

    private func past(_ stem: String?) -> String? {
        guard let stem, let last = stem.last else { return nil }
        if "pkfθʃsʧ".contains(last) { return stem + "t" }
        if last == "d" { return stem + (british ? "ɪd" : "ᵻd") }
        if last != "t" { return stem + "d" }
        let chars = Array(stem)
        if british || chars.count < 2 { return stem + "ɪd" }
        if Self.usTaus.contains(chars[chars.count - 2]) { return String(chars.dropLast()) + "ɾᵻd" }
        return stem + "ᵻd"
    }

    func stemED(_ word: String, _ tag: String?, _ stress: Double?, _ ctx: Context) -> String? {
        guard word.count >= 4, word.hasSuffix("d") else { return nil }
        let stem: String
        if !word.hasSuffix("dd"), isKnown(String(word.dropLast()), tag) {
            stem = String(word.dropLast())
        } else if word.count > 4, word.hasSuffix("ed"), !word.hasSuffix("eed"), isKnown(String(word.dropLast(2)), tag) {
            stem = String(word.dropLast(2))
        } else if word.count > 4, word.hasSuffix("ied"), isKnown(String(word.dropLast(3)) + "y", tag) {
            stem = String(word.dropLast(3)) + "y" // "copied"
        } else {
            return nil
        }
        return past(lookup(stem, tag, stress, ctx))
    }

    private func progressive(_ stem: String?) -> String? {
        guard let stem, !stem.isEmpty else { return nil }
        let chars = Array(stem)
        if british { return stem + "ɪŋ" }
        if chars.count > 1, chars.last == "t", Self.usTaus.contains(chars[chars.count - 2]) {
            return String(chars.dropLast()) + "ɾɪŋ"
        }
        return stem + "ɪŋ"
    }

    func stemING(_ word: String, _ tag: String?, _ stress: Double?, _ ctx: Context) -> String? {
        guard word.count >= 5, word.hasSuffix("ing") else { return nil }
        let base = String(word.dropLast(3))
        let stem: String
        if word.count > 5, isKnown(base, tag) {
            stem = base
        } else if isKnown(base + "e", tag) {
            stem = base + "e"
        } else if word.count > 5, Self.doubledBeforeING(word), isKnown(String(word.dropLast(4)), tag) {
            stem = String(word.dropLast(4))
        } else {
            return nil
        }
        let sounds = lookup(stem, tag, stress, ctx)
        // The silent r comes back before a vowel: "wear" is "wˈɛː", "wearing" is "wˈɛːɹɪŋ".
        if british, stem.hasSuffix("r") || stem.hasSuffix("re"), let sounds, let last = sounds.last, "əː".contains(last) {
            return sounds + "ɹɪŋ"
        }
        return progressive(sounds)
    }

    /// "running", "stopping", "packing": a doubled consonant (or "ck") before "ing".
    static func doubledBeforeING(_ word: String) -> Bool {
        if word.hasSuffix("cking") { return true }
        let c = Array(word.dropLast(3))
        guard c.count >= 2, c[c.count - 1] == c[c.count - 2] else { return false }
        return "bcdgklmnprstvxz".contains(c[c.count - 1])
    }

    // MARK: Stress

    /// misaki's apply_stress. nil leaves the sounds as they are; below -1 removes all stress; -1 (or 0 / -0.5 on a
    /// stressed word) lowers primary to secondary; 0...1 adds a secondary to an unstressed word; above 1 adds a primary.
    static func applyStress(_ ps: String, _ stress: Double?) -> String {
        guard let stress else { return ps }
        let hasPrimary = ps.contains(primary), hasAny = ps.contains(primary) || ps.contains(secondary)
        let hasVowel = ps.contains { vowels.contains($0) }
        if stress < -1 {
            return ps.filter { $0 != primary && $0 != secondary }
        }
        if stress == -1 || ((stress == 0 || stress == -0.5) && hasPrimary) {
            return String(ps.filter { $0 != secondary }.map { $0 == primary ? secondary : $0 })
        }
        if [0, 0.5, 1].contains(stress), !hasAny {
            return hasVowel ? restress(String(secondary) + ps) : ps
        }
        if stress >= 1, !hasPrimary, ps.contains(secondary) {
            return String(ps.map { $0 == secondary ? primary : $0 })
        }
        if stress > 1, !hasAny {
            return hasVowel ? restress(String(primary) + ps) : ps
        }
        return ps
    }

    /// Moves each stress mark to just before the next vowel.
    static func restress(_ ps: String) -> String {
        let chars = Array(ps)
        var keyed: [(Double, Character)] = chars.enumerated().map { (Double($0.offset), $0.element) }
        for (i, c) in chars.enumerated() where c == primary || c == secondary {
            if let j = chars[i...].firstIndex(where: { vowels.contains($0) }) {
                keyed[i] = (Double(j) - 0.5, c)
            }
        }
        return String(keyed.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map(\.element.1))
    }

    static func weight(_ ps: String) -> Int { ps.reduce(0) { $0 + (diphthongs.contains($1) ? 2 : 1) } }

    /// misaki's resolve_tokens for the parts of one written word.
    static func balance(_ pieces: [(text: String, ps: String)]) -> [String] {
        var out = pieces.map(\.ps)
        let indexed = out.enumerated().filter { !$0.element.isEmpty }
            .map { (primary: $0.element.contains(primary), weight: weight($0.element), index: $0.offset) }
        if indexed.count == 2, pieces[indexed[0].index].text.count == 1 {
            out[indexed[1].index] = applyStress(out[indexed[1].index], -0.5)
            return out
        }
        let stressed = indexed.filter(\.primary).count
        if indexed.count < 2 || stressed <= (indexed.count + 1) / 2 { return out }
        let sorted = indexed.sorted { a, b in
            if a.primary != b.primary { return !a.primary }
            if a.weight != b.weight { return a.weight < b.weight }
            return a.index < b.index
        }
        for item in sorted.prefix(indexed.count / 2) {
            out[item.index] = applyStress(out[item.index], -0.5)
        }
        return out
    }
}
