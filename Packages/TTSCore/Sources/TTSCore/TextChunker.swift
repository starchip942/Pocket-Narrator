/// Splits any length of text into small pieces for the model (spec §5).
/// Rules: never cut mid-sentence unless a single sentence is longer than the limit;
/// then cut at clause marks, then at spaces, and only as a last resort mid-word.
public struct TextChunker: Sendable {
    public struct Chunk: Equatable, Sendable {
        public let index: Int
        public let text: String
        /// True if this chunk ends a paragraph (the player adds a slightly longer pause).
        public let endsParagraph: Bool
    }

    /// Maximum characters per chunk. Kokoro handles a few sentences per pass; 300 is a safe default.
    public var maxCharacters: Int

    public init(maxCharacters: Int = 300) {
        precondition(maxCharacters >= 20, "maxCharacters too small")
        self.maxCharacters = maxCharacters
    }

    static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "vs", "etc", "e.g", "i.e",
        "no", "fig", "mt", "inc", "ltd", "co", "jan", "feb", "mar", "apr", "jun", "jul",
        "aug", "sep", "sept", "oct", "nov", "dec", "u.s", "u.k", "approx", "dept", "est", "gen", "sgt", "lt", "col", "capt", "rev", "sen", "rep", "gov", "ave", "blvd", "corp", "vol", "pp",
    ]

    public func chunks(for text: String) -> [Chunk] {
        var result: [Chunk] = []
        let paragraphs = Self.paragraphs(in: text)
        for paragraph in paragraphs {
            let sentences = Self.sentences(in: paragraph).flatMap { splitLong($0) }
            var current = ""
            var pieces: [String] = []
            for sentence in sentences {
                if current.isEmpty {
                    current = sentence
                } else if current.count + 1 + sentence.count <= maxCharacters {
                    current += " " + sentence
                } else {
                    pieces.append(current)
                    current = sentence
                }
            }
            if !current.isEmpty { pieces.append(current) }
            // Marks on their own ("* * *" between scenes) have nothing to read, and some voices make noise from them.
            pieces.removeAll { !$0.contains { $0.isLetter || $0.isNumber } }
            for (i, piece) in pieces.enumerated() {
                result.append(Chunk(index: result.count, text: piece, endsParagraph: i == pieces.count - 1))
            }
        }
        return result
    }

    /// True if there's a letter from the Latin alphabet. The voices read English, so a part without any (a quote in
    /// Japanese or Arabic) may come out as nothing.
    public static func hasLatinLetters(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.isAlphabetic && ($0.value < 0x250 || (0x1E00...0x1EFF).contains($0.value)) }
    }

    // MARK: - Paragraphs

    static func paragraphs(in text: String) -> [String] {
        let normalized = text.replacingAll("\r\n", with: "\n").replacingAll("\r", with: "\n")
        var paragraphs: [String] = []
        var current: [String] = []
        for rawLine in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = collapseWhitespace(String(rawLine))
            if line.isEmpty {
                if !current.isEmpty { paragraphs.append(current.joined(separator: " ")); current = [] }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { paragraphs.append(current.joined(separator: " ")) }
        return paragraphs
    }

    static func collapseWhitespace(_ s: String) -> String {
        var out = ""
        var lastWasSpace = false
        for ch in s {
            if ch.isWhitespace {
                if !lastWasSpace && !out.isEmpty { out.append(" ") }
                lastWasSpace = true
            } else {
                out.append(ch)
                lastWasSpace = false
            }
        }
        if out.last == " " { out.removeLast() }
        return out
    }

    // MARK: - Sentences

    static let terminators: Set<Character> = [".", "!", "?", "…", "。", "！", "？"]
    static let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]", "»"]

    static func sentences(in paragraph: String) -> [String] {
        let chars = Array(paragraph)
        var sentences: [String] = []
        var start = 0
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if terminators.contains(c) {
                // Swallow runs like "?!" or "..." and closing quotes/brackets.
                var end = i
                while end + 1 < chars.count, terminators.contains(chars[end + 1]) { end += 1 }
                while end + 1 < chars.count, closers.contains(chars[end + 1]) { end += 1 }
                let atEnd = end + 1 >= chars.count
                let followedBySpace = !atEnd && chars[end + 1] == " "
                if (atEnd || followedBySpace) && !isFalseStop(chars: chars, dotIndex: i, sentenceStart: start) {
                    let s = String(chars[start...end]).trimmingSpaces()
                    if !s.isEmpty { sentences.append(s) }
                    start = end + 1
                    i = end + 1
                    continue
                }
                i = end + 1
                continue
            }
            i += 1
        }
        if start < chars.count {
            let s = String(chars[start...]).trimmingSpaces()
            if !s.isEmpty { sentences.append(s) }
        }
        return sentences
    }

    /// "Dr. Smith", "e.g. this", "3.5" and single initials ("J. R. R.") are not sentence ends.
    static func isFalseStop(chars: [Character], dotIndex: Int, sentenceStart: Int) -> Bool {
        guard chars[dotIndex] == "." else { return false }
        // The word before the dot.
        var j = dotIndex - 1
        while j >= sentenceStart, chars[j] != " " { j -= 1 }
        let word = String(chars[(j + 1)..<dotIndex]).lowercased()
            .trimmingCharacters(in: ["(", "\"", "'", "“", "‘"])
        if word.isEmpty { return false }
        if abbreviations.contains(word) { return true }
        if word.count == 1, word.first!.isLetter { return true } // initials
        // "9 a.m. sharp", "the U.S.A. is": dotted letters end a sentence only before a capital ("5 p.m. Then").
        let letters = word.split(separator: ".", omittingEmptySubsequences: false)
        if letters.count > 1, letters.allSatisfy({ $0.count == 1 && $0.first!.isLetter }) {
            var next = dotIndex + 1
            while next < chars.count, chars[next] == " " { next += 1 }
            guard next < chars.count else { return false }
            return !chars[next].isUppercase || MisakiG2P.goesOn(Substring(String(chars[next..<min(chars.count, next + 12)])))
        }
        return false
    }

    // MARK: - Over-long sentences

    func splitLong(_ sentence: String) -> [String] {
        if sentence.count <= maxCharacters { return [sentence] }
        var pieces: [String] = []
        var rest = Substring(sentence)
        // Not `rest.count`: counting all that's left for every piece takes minutes on a book without full stops.
        while let end = rest.index(rest.startIndex, offsetBy: maxCharacters, limitedBy: rest.endIndex), end < rest.endIndex {
            let window = rest[..<end]
            let cut = Self.bestCut(in: window, minimum: maxCharacters / 3)
            let piece = String(rest[..<cut]).trimmingSpaces()
            if !piece.isEmpty { pieces.append(piece) }
            rest = rest[cut...].drop(while: { $0 == " " })
        }
        let tail = String(rest).trimmingSpaces()
        if !tail.isEmpty { pieces.append(tail) }
        return pieces
    }

    /// Prefer a clause mark (, ; : —), then a space, else a hard cut at the window end.
    static func bestCut(in window: Substring, minimum: Int) -> Substring.Index {
        let clauseMarks: Set<Character> = [",", ";", ":", "—", "–"]
        var lastClause: Substring.Index?
        var lastSpace: Substring.Index?
        var offset = 0
        for idx in window.indices {
            offset += 1
            guard offset >= minimum else { continue }
            let ch = window[idx]
            if clauseMarks.contains(ch) { lastClause = window.index(after: idx) }
            if ch == " " { lastSpace = idx }
        }
        return lastClause ?? lastSpace ?? window.endIndex
    }
}

extension String {
    func replacingAll(_ target: String, with replacement: String) -> String {
        guard !target.isEmpty else { return self }
        return self.split(separator: target, omittingEmptySubsequences: false).joined(separator: replacement)
    }

    func trimmingSpaces() -> String {
        String(self.drop(while: { $0.isWhitespace }).reversed().drop(while: { $0.isWhitespace }).reversed())
    }

    func trimmingCharacters(in set: Set<Character>) -> String {
        String(self.drop(while: { set.contains($0) }).reversed().drop(while: { set.contains($0) }).reversed())
    }
}
