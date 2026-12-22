import Foundation

/// How a part of a reading is handed to Kokoro, and how its audio is joined.
///
/// Kokoro makes its own pauses at commas and full stops, and they sound right. An earlier version looked for quiet
/// stretches and lengthened them to fixed pauses; measured against the model's own timings, 4 in 10 landed inside a word
/// ("twel...ve p.m."), because the short closure of a p, t or k is as quiet as a comma. Now nothing is changed inside
/// a pass. Only the pause between passes is ours, and that's always at the end of a sentence or clause.
public enum KokoroPhrasing {
    /// Passes shorter than this sound flat and rushed, so a short sentence is read together with its neighbour.
    static let shortest = 60
    /// Above this Kokoro hurries, and sherpa-onnx cuts at the next space once a pass has 400 sounds.
    static let longest = 380

    static let ends: Set<Character> = [".", "!", "?", "…"]
    private static let closers: Set<Character> = ["”", "\"", ")"]
    private static let clauses: Set<Character> = [",", ";", ":", "—"]

    /// The sounds of a part, split into passes of one or a few whole sentences.
    public static func passes(_ sounds: String) -> [String] {
        var out: [String] = []
        for sentence in sentences(sounds).flatMap(split) {
            if let last = out.last, last.count < shortest || sentence.count < shortest, last.count + sentence.count < longest {
                out[out.count - 1] = last + " " + sentence
            } else {
                out.append(sentence)
            }
        }
        return out.map(closed)
    }

    static func sentences(_ sounds: String) -> [String] {
        let c = Array(sounds)
        var out: [String] = []
        var start = 0, i = 0
        while i < c.count {
            if ends.contains(c[i]) {
                while i + 1 < c.count, ends.contains(c[i + 1]) || closers.contains(c[i + 1]) { i += 1 }
                if i + 1 >= c.count || c[i + 1] == " " {
                    out.append(String(c[start...i]).trimmingCharacters(in: .whitespaces))
                    start = i + 1
                }
            }
            i += 1
        }
        if start < c.count { out.append(String(c[start...]).trimmingCharacters(in: .whitespaces)) }
        return out.filter { $0.contains { !ends.contains($0) && !closers.contains($0) && !clauses.contains($0) && $0 != " " } }
    }

    /// A sentence that's too long, cut after a comma (or at a space when it has none), never inside a word.
    static func split(_ sentence: String) -> [String] {
        var rest = Substring(sentence)
        var out: [String] = []
        while rest.count > longest {
            let window = rest.prefix(longest)
            let early = window.index(window.startIndex, offsetBy: longest / 3)
            let cut = window[early...].lastIndex { clauses.contains($0) }.map { rest.index(after: $0) }
                ?? window[early...].lastIndex(of: " ") ?? window.endIndex
            let piece = rest[..<cut].trimmingCharacters(in: .whitespaces)
            // A comma keeps the voice up: the sentence goes on.
            if !piece.isEmpty { out.append(piece.last.map(clauses.contains) == true ? piece : piece + ",") }
            rest = rest[cut...].drop { $0 == " " }
        }
        let last = rest.trimmingCharacters(in: .whitespaces)
        if !last.isEmpty { out.append(last) }
        return out
    }

    /// Without a mark at the end ("Chapter one") Kokoro swallows the last sound.
    static func closed(_ pass: String) -> String {
        guard let last = pass.last(where: { !closers.contains($0) && $0 != " " }) else { return pass }
        return ends.contains(last) || clauses.contains(last) ? pass : pass + "."
    }

    /// Seconds of silence between this pass and the next. `trimmed` leaves about 0.11 s more.
    public static func pause(after pass: String) -> Double {
        guard let mark = pass.last(where: { !closers.contains($0) && $0 != " " }) else { return 0 }
        return ends.contains(mark) ? 0.38 : clauses.contains(mark) ? 0.12 : 0
    }

    /// A pass without its silent start and end. The end keeps 80 ms, so a soft last sound ("s", "f") isn't cut off.
    public static func trimmed(_ samples: [Float], sampleRate: Int, threshold: Float = 0.003) -> [Float] {
        guard let first = samples.firstIndex(where: { abs($0) > threshold }),
              let last = samples.lastIndex(where: { abs($0) > threshold }) else { return [] }
        return Array(samples[max(0, first - sampleRate * 30 / 1000)...min(samples.count - 1, last + sampleRate * 80 / 1000)])
    }
}
