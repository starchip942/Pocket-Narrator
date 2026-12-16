import Foundation
import TTSCore

/// importlab words <lexicon> <text> <guesses.json> <out-lexicon> [voice .onnx.json]
/// Runs PiperWords exactly as PiperEngine.prepareText does, with guesses standing in for Kokoro's guesser.
func runWords(_ a: [String]) throws {
    let lexicon = try String(contentsOfFile: a[0], encoding: .utf8)
    var known = PiperWords.lexiconWords(lexicon)
    let guesses = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: a[2]))) as! [String: String]
    let (text, unknown) = PiperWords.respell(a[1], known: { known.contains($0) })
    print("TEXT \(text)")
    print("UNKNOWN \(unknown)")
    let pairs = a.count > 4 ? PiperConversion.pairs(try PiperConfig(json: Data(contentsOf: URL(fileURLWithPath: a[4])))) : [:]
    var added = ""
    for word in unknown {
        guard let g = guesses[word], let line = PiperWords.lexiconLine(word: word, kokoro: g) else { print("  no guess: \(word)"); continue }
        let final = PiperConversion.lexiconLine(Substring(line), pairs: pairs)
        print("  + \(final)")
        added += final + "\n"
        known.insert(word)
    }
    let base = a.count > 4 ? PiperConversion.lexicon(lexicon, for: try PiperConfig(json: Data(contentsOf: URL(fileURLWithPath: a[4])))) : lexicon
    try (base + (base.hasSuffix("\n") ? "" : "\n") + added).write(toFile: a[3], atomically: true, encoding: .utf8)
}
