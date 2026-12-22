import XCTest
@testable import TTSCore

final class KokoroPhrasingTests: XCTestCase {
    func testShortSentencesAreReadWithTheirNeighbour() {
        XCTAssertEqual(KokoroPhrasing.passes("həlˈO. hˌW ɑɹ ju?"), ["həlˈO. hˌW ɑɹ ju?"])
        let long = String(repeating: "wˈɜɹd ", count: 15) + "ˈɛnd."
        XCTAssertEqual(KokoroPhrasing.passes(long + " " + long), [long, long])
        XCTAssertEqual(KokoroPhrasing.passes(long + " nˈO."), [long + " nˈO."])
    }

    func testNoPassIsTooLongAndNoWordIsCut() {
        let words = (0..<300).map { "wˈɜɹd\($0 % 10 == 9 ? "," : "")" }.joined(separator: " ")
        let passes = KokoroPhrasing.passes(words)
        XCTAssertGreaterThan(passes.count, 3)
        for p in passes { XCTAssertLessThanOrEqual(p.count, KokoroPhrasing.longest + 1) }
        XCTAssertEqual(passes.joined(separator: " ").filter { $0 != "," && $0 != "." }, words.filter { $0 != "," })
        // No commas at all: cut at spaces, and the voice stays up.
        let bare = KokoroPhrasing.passes(Array(repeating: "wˈɜɹd", count: 200).joined(separator: " "))
        XCTAssertTrue(bare.dropLast().allSatisfy { $0.hasSuffix("wˈɜɹd,") })
    }

    func testEveryPassEndsWithAMark() {
        XCTAssertEqual(KokoroPhrasing.passes("ʧˈæptəɹ wˈʌn"), ["ʧˈæptəɹ wˈʌn."])
        XCTAssertEqual(KokoroPhrasing.passes("“həlˈO”"), ["“həlˈO”."])
        XCTAssertEqual(KokoroPhrasing.passes("“həlˈO!”"), ["“həlˈO!”"])
        XCTAssertEqual(KokoroPhrasing.passes(" . "), [])
    }

    func testPauses() {
        XCTAssertEqual(KokoroPhrasing.pause(after: "ɡˈO!”"), 0.38)
        XCTAssertEqual(KokoroPhrasing.pause(after: "ɡˈO,"), 0.12)
    }

    /// The silence at the ends goes, everything between stays exactly as the model made it.
    func testTrimmingKeepsTheSoundAndTheSoftEnding() {
        let quiet = [Float](repeating: 0, count: 12_000), loud = [Float](repeating: 0.5, count: 2_400), soft = [Float](repeating: 0.004, count: 1_200)
        let out = KokoroPhrasing.trimmed(quiet + loud + quiet + loud + soft + quiet, sampleRate: 24_000)
        XCTAssertEqual(out.count, 720 + 2_400 + 12_000 + 2_400 + 1_200 + 1_920)
        XCTAssertEqual(KokoroPhrasing.trimmed(quiet, sampleRate: 24_000), [])
    }
}
