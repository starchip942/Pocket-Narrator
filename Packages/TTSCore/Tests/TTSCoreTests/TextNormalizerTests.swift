import XCTest
@testable import TTSCore

final class TextNormalizerTests: XCTestCase {
    private func n(_ s: String) -> String { TextNormalizer.normalize(s) }

    func testNumbers() {
        XCTAssertEqual(n("I have 3 cats."), "I have three cats.")
        XCTAssertEqual(n("It costs 12,500 a year"), "It costs twelve thousand five hundred a year")
        XCTAssertEqual(n("Pi is 3.14"), "Pi is three point one four")
        XCTAssertEqual(n("It was -5 outside"), "It was minus five outside")
        XCTAssertEqual(n("Agent 007"), "Agent zero zero seven")
        XCTAssertEqual(TextNormalizer.words(1_000_021), "one million twenty-one")
    }

    func testMoneyAndPercent() {
        XCTAssertEqual(n("Only $5."), "Only five dollars.")
        XCTAssertEqual(n("It was $1 and £2.50"), "It was one dollar and two pounds and fifty cents")
        XCTAssertEqual(n("$2.5 million"), "two point five million dollars")
        XCTAssertEqual(n("Up 50% today"), "Up fifty percent today")
    }

    func testTimesOrdinalsYears() {
        XCTAssertEqual(n("Meet at 10:30"), "Meet at ten thirty")
        XCTAssertEqual(n("Meet at 9:05 pm"), "Meet at nine oh five p m")
        XCTAssertEqual(n("At 7:00."), "At seven o'clock.")
        XCTAssertEqual(n("The 21st floor"), "The twenty-first floor")
        XCTAssertEqual(n("my 2nd try"), "my second try")
        XCTAssertEqual(n("In 1999 and 2005 and 2026."), "In nineteen ninety-nine and two thousand five and twenty twenty-six.")
        XCTAssertEqual(n("the 1990s"), "the nineteen nineties")
    }

    func testShortForms() {
        XCTAssertEqual(n("Dr. Smith met Mr. Jones."), "Doctor Smith met Mister Jones.")
        XCTAssertEqual(n("Cats, dogs, etc. are fine"), "Cats, dogs, et cetera are fine")
        XCTAssertEqual(n("Fruit, e.g. apples"), "Fruit, for example apples")
        XCTAssertEqual(n("Tom & Jerry"), "Tom and Jerry")
        XCTAssertEqual(n("St. Louis is on Main St."), "Saint Louis is on Main Street")
        XCTAssertEqual(n("Room No. 5"), "Room number five")
    }

    func testPlainTextUnchanged() {
        let text = "Nothing to change here. Just words."
        XCTAssertEqual(n(text), text)
    }
}
