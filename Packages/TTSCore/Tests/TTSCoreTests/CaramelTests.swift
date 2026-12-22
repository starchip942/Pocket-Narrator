import XCTest
@testable import TTSCore

final class CaramelTests: XCTestCase {
    func testMasteringLiftsAQuietVoiceAndSoftensTreble() {
        func tone(_ f: Double) -> [Float] { (0..<96_000).map { Float(0.01 * sin(2 * .pi * f * Double($0) / 48_000)) } }
        let mixed = zip(tone(400), tone(9_000)).map { $0 + $1 }
        func level(_ x: [Float], _ f: Double) -> Double {
            var re = 0.0, im = 0.0
            for (i, v) in x.enumerated() { re += Double(v) * cos(2 * .pi * f * Double(i) / 48_000); im += Double(v) * sin(2 * .pi * f * Double(i) / 48_000) }
            return 20 * log10((re * re + im * im).squareRoot())
        }
        let plain = VoiceMastering.master(mixed), soft = VoiceMastering.master(mixed, treble: -6)
        XCTAssertGreaterThan(level(plain, 400) - level(mixed, 400), 10)
        XCTAssertEqual((level(soft, 9_000) - level(soft, 400)) - (level(plain, 9_000) - level(plain, 400)), -6, accuracy: 0.4)
    }

    func testStuckVersionsAreNoticed() {
        let text = String(repeating: "word ", count: 20)
        XCTAssertTrue(CaramelVoice.isNormalPace(text, seconds: 6))
        XCTAssertFalse(CaramelVoice.isNormalPace(text, seconds: 14))
        XCTAssertFalse(CaramelVoice.isNormalPace(text, seconds: 2))
        XCTAssertTrue(CaramelVoice.isNormalPace("Hello.", seconds: 2))
        XCTAssertEqual(CaramelVoice.mostSteps(for: text), 108) // 17 seconds
    }

    func testTheModelAlwaysGetsAnEnding() {
        XCTAssertEqual(CaramelVoice.prompt("Chapter one", tone: .normal), "Chapter one.")
        XCTAssertEqual(CaramelVoice.prompt("Ready?", tone: .normal), "Ready?")
        XCTAssertEqual(CaramelVoice.prompt("He said \"go.\"", tone: .normal), "He said \"go.\"")
    }

    func testVoiceIDs() {
        XCTAssertEqual(CaramelVoice.id(.female, .normal), "female")
        XCTAssertEqual(CaramelVoice.id(.male, .happy), "male-happy")
        for speaker in CaramelVoice.Speaker.allCases {
            for tone in CaramelVoice.Tone.allCases {
                let parsed = CaramelVoice.parse(CaramelVoice.id(speaker, tone))
                XCTAssertEqual(parsed.speaker, speaker)
                XCTAssertEqual(parsed.tone, tone)
            }
        }
        XCTAssertEqual(CaramelVoice.parse("gone").speaker, .female)
        XCTAssertEqual(CaramelVoice.parse("male-gone").tone, .normal)
    }

    func testBracketsAtTheStartAreReadNotTakenAsAnInstruction() {
        XCTAssertEqual(CaramelVoice.prompt("Hello.", tone: .normal), "Hello.")
        XCTAssertEqual(CaramelVoice.prompt("Hello.", tone: .happy), "(happy, speaking clearly)Hello.")
        XCTAssertEqual(CaramelVoice.prompt("(Quietly) he left.", tone: .normal), "Quietly, he left.")
        XCTAssertEqual(CaramelVoice.prompt("(See page 4).", tone: .normal), "See page 4.")
        XCTAssertEqual(CaramelVoice.prompt("(never closed", tone: .normal), "never closed.")
        XCTAssertEqual(CaramelVoice.prompt("He left (quietly).", tone: .normal), "He left (quietly).")
    }

    private func tokenizer(_ words: [String], merges: [String]) throws -> CaramelTokenizer {
        var vocab: [String: Int] = ["<unk>": 0, "<s>": 1]
        for value in 0..<256 { vocab[String(format: "<0x%02X>", value)] = 1000 + value }
        for word in words { vocab[word] = vocab.count + 5000 }
        let json = try JSONSerialization.data(withJSONObject: ["model": ["vocab": vocab, "merges": merges]])
        return try CaramelTokenizer(json: json)
    }

    func testTokenizerMergesInRankOrderAndFallsBackToBytes() throws {
        let words = ["▁", "h", "i", "▁h", "hi", "▁hi"]
        let t = try tokenizer(words, merges: ["h i", "▁ h", "▁ hi"])
        func id(_ word: String) -> Int { 5258 + words.firstIndex(of: word)! }
        XCTAssertEqual(t.encode("hi"), [1, id("▁hi")])
        XCTAssertEqual(t.encode("hi  \n hi"), [1, id("▁hi"), id("▁hi")])
        XCTAssertEqual(t.encode("é"), [1, id("▁"), 1000 + 0xC3, 1000 + 0xA9])
        XCTAssertEqual(t.encode("  "), [1])
        XCTAssertThrowsError(try CaramelTokenizer(json: Data("{}".utf8)))
    }

    /// As quiet as VoxCPM2's Walter: about 28 dB under the target.
    func testMasteringReachesTheTargetFromAVeryQuietVoice() {
        let quiet = (0..<96_000).map { Float(0.008 * sin(Double($0) * 0.05)) }
        XCTAssertEqual(VoiceMastering.loudness(VoiceMastering.master(quiet).map(Double.init))!, -16, accuracy: 0.3)
    }

    /// Imported Piper voices are 16 or 22.05 kHz, and Kokoro is 24 kHz without its upscaler.
    func testMasteringAtOtherSampleRates() {
        for rate in [16_000, 22_050, 24_000, 44_100, 48_000] {
            // A 997 Hz sine at full scale is -3.01 LUFS (BS.1770's own check).
            let sine = (0..<(rate * 2)).map { sin(2 * Double.pi * 997 * Double($0) / Double(rate)) }
            XCTAssertEqual(VoiceMastering.loudness(sine, sampleRate: rate)!, -3.01, accuracy: 0.05, "\(rate)")
            let out = VoiceMastering.master(sine.map { Float($0 * 0.02) }, sampleRate: rate)
            XCTAssertEqual(out.count, sine.count)
            XCTAssertEqual(VoiceMastering.loudness(out.map(Double.init), sampleRate: rate)!, -16, accuracy: 0.3, "\(rate)")
        }
    }

    /// Ordinary speech levels in, one loudness out, and never over the ceiling.
    func testMasteringEvensOutLoudness() {
        func tone(_ level: Float) -> [Float] {
            (0..<96_000).map { i in level * sin(Float(i) * 0.03) * (i % 24_000 < 16_000 ? 1 : 0.02) }
        }
        let quiet = VoiceMastering.master(tone(0.05)), loud = VoiceMastering.master(tone(0.6))
        XCTAssertEqual(quiet.count, 96_000)
        let a = VoiceMastering.loudness(quiet.map(Double.init))!, b = VoiceMastering.loudness(loud.map(Double.init))!
        XCTAssertEqual(a, -16, accuracy: 0.3)
        XCTAssertEqual(b, -16, accuracy: 0.3)
        XCTAssertLessThanOrEqual(loud.map(abs).max()!, 0.857)
        XCTAssertEqual(VoiceMastering.master([Float](repeating: 0, count: 100)), [Float](repeating: 0, count: 100))
        XCTAssertEqual(VoiceMastering.master([]).count, 0)
        XCTAssertTrue(VoiceMastering.master([0.5, -0.5, 0.2]).allSatisfy(\.isFinite))
    }
}
