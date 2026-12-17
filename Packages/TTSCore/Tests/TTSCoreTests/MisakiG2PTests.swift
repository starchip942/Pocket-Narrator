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

    func testTokenizerKeepsContractionsAndHyphens() {
        XCTAssertEqual(MisakiG2P.tokenize("don't well-known dogs' end.").map(\.text),
                       ["don't", "well-known", "dogs'", "end", "."])
    }
}

final class MisakiSegmentTests: XCTestCase {
    private let g2p = MisakiG2P(
        gold: ["wait": .simple("wˈAt"), "then": .simple("ðˈɛn"), "go": .simple("ɡˈO"), "stop": .simple("stˈɑp"),
               "i": .simple("ˈI"), "said": .simple("sˈɛd"), "now": .simple("nˈW"), "NASA": .simple("nˈæsə")],
        silver: [:])

    func testCommasAndFullStopsBecomePauses() {
        let s = g2p.segments("Wait, then go. Go!")
        XCTAssertEqual(s.map(\.sounds), ["wˈAt,", "ðˈɛn ɡˈO.", "ɡˈO!"])
        XCTAssertEqual(s.map(\.pause), [0.18, 0.42, 0.42])
        XCTAssertEqual(s.map(\.emphasized), [false, false, false])
    }

    func testCapitalWordsAreEmphasizedButInitialsAreNot() {
        let s = g2p.segments("I said STOP now, NASA said go")
        XCTAssertEqual(s.map(\.sounds), ["ˌI sˈɛd", "stˈɑp", "nˈW,", "nˈæsə sˈɛd ɡˈO"])
        XCTAssertEqual(s.map(\.emphasized), [false, true, false, false])
        XCTAssertEqual(s.map(\.pause), [0, 0, 0.18, 0])
    }

    func testPunctuationOnlyPiecesFoldIntoThePause() {
        let s = g2p.segments("Go... then go")
        XCTAssertEqual(s.first?.sounds, "ɡˈO...")
        XCTAssertEqual(s.count, 2)
    }
}
