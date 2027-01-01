import XCTest
@testable import TTSCore

/// Texts that once froze the app: long runs of blank lines, spaces and signs took minutes to prepare.
final class OddTextTests: XCTestCase {
    func testLongRunsAreQuick() {
        for unit in ["\n", " ", "\t", " \n", "-", "- ", "*", "** ", "_", "=", ".", "\"", "#\n", "1-", "a-", "[", "Hello there, "] {
            let text = "Start here. " + String(repeating: unit, count: 50_000 / unit.count) + " The end."
            let started = Date()
            let chunks = TextChunker().chunks(for: TextNormalizer.normalize(text))
            // Seconds on a slow build machine, minutes before the fix.
            XCTAssertLessThan(Date().timeIntervalSince(started), 20, unit.debugDescription)
            XCTAssertEqual(chunks.first?.text.hasPrefix("Start here."), true, unit.debugDescription)
            XCTAssertEqual(chunks.last?.text.hasSuffix("The end."), true, unit.debugDescription)
        }
    }

    func testTidied() {
        XCTAssertEqual(TextNormalizer.tidied("a  \t b\r\n\r\n\r\n\r\n  c\rd"), "a b\n\nc\nd")
        XCTAssertEqual(TextNormalizer.tidied("a " + String(repeating: "-", count: 500) + " 1111111111111111"), "a ------------ 1111111111111111")
    }

    func testBlocksKeepEveryCharacter() {
        let texts = ["Short.", String(repeating: "One line of text.\n\n", count: 900), String(repeating: "x", count: 9_001),
                     String(repeating: "A sentence here. ", count: 900), String(repeating: "no stops ", count: 900)]
        for text in texts {
            let blocks = TextNormalizer.blocks(of: text)
            XCTAssertEqual(blocks.joined(), text)
            XCTAssertTrue(blocks.allSatisfy { !$0.isEmpty && $0.count <= 4_000 })
        }
        XCTAssertTrue(TextNormalizer.blocks(of: texts[1]).allSatisfy { $0.hasSuffix("\n\n") })
    }

    func testStoppingEndsEarly() async {
        let text = String(repeating: "On 12/24 it cost $5. ", count: 50_000)
        let work = Task.detached { TextNormalizer.normalize(text) }
        work.cancel()
        let started = Date()
        _ = await work.value
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testHeartsAndMinutes() {
        func n(_ s: String) -> String { TextNormalizer.normalize(s) }
        XCTAssertEqual(n("I <3 you"), "I love you")
        XCTAssertEqual(n("I <3 New York."), "I love New York.")
        XCTAssertEqual(n("Love you <3"), "Love you")
        XCTAssertEqual(n("Thanks <3!"), "Thanks!")
        XCTAssertEqual(n("If x <3 then stop"), "If x is less than three then stop")
        XCTAssertEqual(n("It was <30 degrees"), "It was is less than thirty degrees")
        XCTAssertEqual(n("Bake for 45m."), "Bake for forty-five minutes.")
        XCTAssertEqual(n("It takes 1h 30m"), "It takes one hour thirty minutes")
        XCTAssertEqual(n("Take a 5m break"), "Take a five minutes break")
        XCTAssertEqual(n("She ran for 45m."), "She ran for forty-five meters.")
        XCTAssertEqual(n("The pool is 50m long"), "The pool is fifty meters long")
        XCTAssertEqual(n("It got 5m views"), "It got five million views")
    }
}
