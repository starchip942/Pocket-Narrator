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

    /// Values from misaki's own British dictionaries.
    func testBritishVoicesGetBritishSounds() {
        for (american, british) in ["hˈɑt": "hˈɒt", "dˈɔɹ": "dˈɔː", "hˈɪɹ": "hˈɪə", "ðˈɛɹ": "ðˈɛː", "bˈɛɾəɹ": "bˈɛtə", "nˈɜɹs": "nˈɜːs",
                                    "hˈæpi": "hˈapi", "pˈɑɹɾi": "pˈɑːti", "ɹˈAdiO": "ɹˈAdɪQ", "sˈi": "sˈiː", "kˈɔt": "kˈɔːt"] {
            XCTAssertEqual(BritishSounds.from(american), british)
            XCTAssertEqual(BritishSounds.from(british), british)
        }
        let g = MisakiG2P(gold: ["wear": .simple("wˈɛː"), "start": .simple("stˈɑːt"), "need": .simple("nˈiːd"), "box": .simple("bˈɒks"),
                                 "go": .simple("ɡˈQ"), "draw": .simple("dɹˈɔː")],
                          silver: [:], extras: ["kevin": "kˈɛvən", "carter": "kˈɑɹTəɹ"], british: true)
        XCTAssertEqual(g.phonemize("wearing"), "wˈɛːɹɪŋ")
        XCTAssertEqual(g.phonemize("drawing"), "dɹˈɔːɪŋ")
        XCTAssertEqual(g.phonemize("started needed boxes"), "stˈɑːtɪd nˈiːdɪd bˈɒksɪz")
        XCTAssertEqual(g.phonemize("Carter's zorb", fallback: { _ in "zˈɔɹb" }), "kˈɑːtəz zˈɔːb")
    }
}
