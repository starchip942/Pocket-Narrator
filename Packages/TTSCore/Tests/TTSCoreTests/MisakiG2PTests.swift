import XCTest
@testable import TTSCore

/// Expected values come from hexgrad/misaki (the G2P Kokoro was trained with), run on the same sentences.
final class MisakiG2PTests: XCTestCase {
    private func g2p() -> MisakiG2P {
        MisakiG2P(
            gold: ["the": .simple("ði"), "apple": .simple("ˈæpᵊl"), "box": .simple("bˈɑks"), "is": .simple("ɪz"),
                   "in": .simple("ɪn"), "a": .simple("ˈA"), "and": .simple("ænd"), "I": .simple("ˈI"),
                   "want": .simple("wˈɑnt"), "to": .simple("tu"), "go": .simple("ɡˈO"), "store": .simple("stˈɔɹ"),
                   "think": .simple("θˈɪŋk"), "cat": .simple("kˈæt"), "jump": .simple("ʤˈʌmp"), "want's": .simple("x"),
                   "G": .simple("ʤˈi"), "P": .simple("pˈi"), "U": .simple("jˈu"),
                   "live": .byTag(["DEFAULT": "lˈIv", "VERB": "lˈɪv"])],
            silver: [:])
    }

    func testSmallWordsFollowTheNextWord() {
        XCTAssertEqual(g2p().phonemize("I think the apple is in a box, and I want to go to the store.",
                                       tags: nil),
                       "ˌI θˈɪŋk ði ˈæpᵊl ɪz ɪn ɐ bˈɑks, ænd ˌI wˈɑnt tə ɡˈO tə ðə stˈɔɹ.")
    }

    func testEndingsAndTags() {
        let g = g2p()
        XCTAssertEqual(g.phonemize("cats jumped"), "kˈæts ʤˈʌmpt")
        XCTAssertEqual(g.phonemize("I live", tags: ["PRP", "VBP"]), "ˌI lˈɪv")
        XCTAssertEqual(g.phonemize("live", tags: ["JJ"]), "lˈIv")
    }

    func testCapitalsAreSpelled() {
        XCTAssertEqual(g2p().phonemize("GPU"), "ʤˌipˌijˈu")
    }

    func testUnknownWordsUseTheFallback() {
        XCTAssertEqual(g2p().phonemize("the zorb", fallback: { $0 == "zorb" ? "zˈɔɹb" : nil }), "ðə zˈɔɹb")
        XCTAssertEqual(g2p().phonemize("the zorb"), "ðə")
    }

    func testQuotesAndDashes() {
        XCTAssertEqual(g2p().phonemize("\"go\" - go"), "“ɡˈO” — ɡˈO")
    }

    func testDottedInitialsAreOneWord() {
        func t(_ s: String) -> [String] { MisakiG2P.tokenize(s).map(\.text) }
        XCTAssertEqual(t("at 9 a.m. sharp"), ["at", "9", "a.m.", "sharp"])
        XCTAssertEqual(t("5 p.m. Then"), ["5", "p.m", ".", "Then"])
        XCTAssertEqual(t("The U.S. Army"), ["The", "U.S.", "Army"])
        XCTAssertEqual(t("in the U.S.A."), ["in", "the", "U.S.A", "."])
        XCTAssertEqual(t("I. Then a.com x.y1"), ["I", ".", "Then", "a", ".", "com", "x", ".", "y1"])
        XCTAssertEqual(g2p().phonemize("G.P.U. go"), "ʤˌipˌijˈu ɡˈO")
        XCTAssertEqual(TextChunker.sentences(in: "At 9 a.m. sharp we go. At 5 p.m. Then no."),
                       ["At 9 a.m. sharp we go.", "At 5 p.m.", "Then no."])
    }

    /// "go/go" ran together as one word.
    func testDroppedSignsStillSeparateWords() {
        XCTAssertEqual(g2p().phonemize("go/go"), "ɡˈO ɡˈO")
    }

    func testTokenizerKeepsContractionsAndHyphens() {
        XCTAssertEqual(MisakiG2P.tokenize("don't well-known dogs' end.").map(\.text),
                       ["don't", "well-known", "dogs'", "end", "."])
    }
}

final class MisakiMarkedAndPauseTests: XCTestCase {
    private let g2p = MisakiG2P(
        gold: ["wait": .simple("wˈAt"), "then": .simple("ðˈɛn"), "go": .simple("ɡˈO"), "stop": .simple("stˈɑp"),
               "i": .simple("ˈI"), "said": .simple("sˈɛd"), "now": .simple("nˈW"), "NASA": .simple("nˈæsə")],
        silver: [:])

    func testCapitalWordsAreMarkedButInitialsAreNot() {
        let (sounds, ranges) = g2p.marked("I said STOP now, NASA said go")
        XCTAssertEqual(sounds, "ˌI sˈɛd stˈɑp nˈW, nˈæsə sˈɛd ɡˈO")
        XCTAssertEqual(ranges.map { String(Array(sounds)[$0]) }, ["stˈɑp"])
    }

    func testMarksSkipTheLastOne() {
        let m = PauseShaper.marks(in: Array("wˈAt, ðˈɛn ɡˈO. ɡˈO!"))
        XCTAssertEqual(m.map(\.target), [0.24, 0.48])
        XCTAssertEqual(PauseShaper.trailingPause(for: "ɡˈO!”"), 0.48)
        XCTAssertEqual(PauseShaper.trailingPause(for: "ɡˈO"), 0)
    }

    /// A tone, 60 ms of silence, a tone: the gap is found and stretched to the comma's pause.
    func testGapIsLengthened() {
        let sr = 24_000
        func tone(_ seconds: Double) -> [Float] { (0..<Int(Double(sr) * seconds)).map { Float(sin(Double($0) * 0.1)) * 0.5 } }
        let audio = tone(0.5) + [Float](repeating: 0, count: sr * 6 / 100) + tone(0.5)
        XCTAssertEqual(PauseShaper.gaps(in: audio, sampleRate: sr).count, 1)
        let shaped = PauseShaper.shape(audio, sampleRate: sr, sounds: "ab, cd")
        let added = Double(shaped.count - audio.count) / Double(sr)
        XCTAssertEqual(added, 0.24 - 0.06, accuracy: 0.02)
        // Faster reading, shorter pause.
        let fast = PauseShaper.shape(audio, sampleRate: sr, sounds: "ab, cd", speed: 2)
        XCTAssertLessThan(fast.count, shaped.count)
    }

    func testEmphasisRaisesLevelWithoutClipping() {
        let audio = [Float](repeating: 0.7, count: 24_000)
        let shaped = PauseShaper.shape(audio, sampleRate: 24_000, sounds: "aaaa bbbb", emphasized: [5..<9])
        XCTAssertGreaterThan(shaped[20_000], 0.8)
        XCTAssertEqual(shaped[2_000], 0.7, accuracy: 0.001)
        XCTAssertLessThanOrEqual(shaped.map(abs).max() ?? 0, 1)
    }
}
