import XCTest
@testable import TTSCore

final class TextChunkerTests: XCTestCase {
    func testShortTextIsOneChunk() {
        let chunks = TextChunker().chunks(for: "Hello world. This is a test.")
        XCTAssertEqual(chunks.map(\.text), ["Hello world. This is a test."])
        XCTAssertTrue(chunks[0].endsParagraph)
    }

    func testEmptyAndWhitespaceGiveNoChunks() {
        XCTAssertTrue(TextChunker().chunks(for: "").isEmpty)
        XCTAssertTrue(TextChunker().chunks(for: "   \n\n \t ").isEmpty)
    }

    func testSentencesAreNeverCutWhenTheyFit() {
        let s1 = String(repeating: "word ", count: 30).trimmingSpaces() + "."   // 150 chars
        let s2 = String(repeating: "next ", count: 30).trimmingSpaces() + "."
        let s3 = String(repeating: "last ", count: 30).trimmingSpaces() + "."
        let chunks = TextChunker(maxCharacters: 320).chunks(for: "\(s1) \(s2) \(s3)")
        XCTAssertEqual(chunks.count, 2)
        XCTAssertEqual(chunks[0].text, "\(s1) \(s2)")
        XCTAssertEqual(chunks[1].text, s3)
        for c in chunks { XCTAssertLessThanOrEqual(c.text.count, 320) }
    }

    func testAbbreviationsDecimalsAndInitialsDoNotEndSentences() {
        let text = "Dr. Smith paid $3.50 for J. R. R. Tolkien's book, e.g. the first one. Then he left!"
        let sentences = TextChunker.sentences(in: text)
        XCTAssertEqual(sentences, [
            "Dr. Smith paid $3.50 for J. R. R. Tolkien's book, e.g. the first one.",
            "Then he left!",
        ])
    }

    func testQuotesAndPunctuationRunsStayWithTheirSentence() {
        let sentences = TextChunker.sentences(in: "He said \"Stop!\" Really?! Yes...")
        XCTAssertEqual(sentences, ["He said \"Stop!\"", "Really?!", "Yes..."])
    }

    func testParagraphsAreSeparateChunksAndMarked() {
        let chunks = TextChunker().chunks(for: "First paragraph.\nStill first.\n\n\nSecond paragraph.")
        XCTAssertEqual(chunks.map(\.text), ["First paragraph. Still first.", "Second paragraph."])
        XCTAssertEqual(chunks.map(\.endsParagraph), [true, true])
        XCTAssertEqual(chunks.map(\.index), [0, 1])
    }

    func testVeryLongSentenceSplitsAtClausesThenSpaces() {
        let clause = "this clause goes on for quite a while"
        let sentence = Array(repeating: clause, count: 20).joined(separator: ", ") + "."
        let chunks = TextChunker(maxCharacters: 120).chunks(for: sentence)
        XCTAssertGreaterThan(chunks.count, 1)
        for c in chunks { XCTAssertLessThanOrEqual(c.text.count, 120) }
        // Every chunk except the last ends at a comma (clause boundary).
        for c in chunks.dropLast() { XCTAssertTrue(c.text.hasSuffix(","), c.text) }
        // Nothing lost.
        let rejoined = chunks.map(\.text).joined(separator: " ")
        XCTAssertEqual(rejoined.filter { !$0.isWhitespace }, sentence.filter { !$0.isWhitespace })
    }

    func testUnbrokenStringStillSplitsSafely() {
        let blob = String(repeating: "a", count: 1_000)
        let chunks = TextChunker(maxCharacters: 100).chunks(for: blob)
        XCTAssertEqual(chunks.count, 10)
        XCTAssertEqual(chunks.map(\.text).joined(), blob)
    }

    func testHugeTextKeepsEveryWordAndStaysUnderLimit() {
        let para = "The quick brown fox jumps over the lazy dog. Mr. Fox was quick! Was the dog lazy? Yes."
        let text = Array(repeating: para, count: 2_000).joined(separator: "\n\n")
        let chunker = TextChunker(maxCharacters: 300)
        let chunks = chunker.chunks(for: text)
        XCTAssertFalse(chunks.isEmpty)
        XCTAssertTrue(chunks.allSatisfy { $0.text.count <= 300 })
        let words = text.split(whereSeparator: \.isWhitespace).count
        let chunkWords = chunks.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
        XCTAssertEqual(words, chunkWords)
    }

    func testWindowsLineEndings() {
        let chunks = TextChunker().chunks(for: "One.\r\n\r\nTwo.")
        XCTAssertEqual(chunks.map(\.text), ["One.", "Two."])
    }

    func testMarksOnTheirOwnAreLeftOut() {
        let chunks = TextChunker().chunks(for: "The end of one scene.\n\n* * *\n\nThe next one.")
        XCTAssertEqual(chunks.map(\.text), ["The end of one scene.", "The next one."])
        XCTAssertEqual(chunks.map(\.index), [0, 1])
        XCTAssertTrue(TextChunker().chunks(for: "... !?").isEmpty)
    }

    func testLatinLetters() {
        XCTAssertTrue(TextChunker.hasLatinLetters("Zoë said こんにちは"))
        XCTAssertFalse(TextChunker.hasLatinLetters("こんにちは。"))
        XCTAssertFalse(TextChunker.hasLatinLetters("Привет, 42"))
    }
}
