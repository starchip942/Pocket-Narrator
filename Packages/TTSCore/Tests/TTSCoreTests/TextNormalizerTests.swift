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
        XCTAssertEqual(n("It was $1 and £2.50"), "It was one dollar and two pounds and fifty pence")
        XCTAssertEqual(n("$2.5 million"), "two point five million dollars")
        XCTAssertEqual(n("Up 50% today"), "Up fifty percent today")
    }

    func testTimesOrdinalsYears() {
        XCTAssertEqual(n("Meet at 10:30"), "Meet at ten thirty")
        XCTAssertEqual(n("Meet at 9:05 pm"), "Meet at nine oh five p.m.")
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
        XCTAssertEqual(n("St. Louis is on Main St."), "Saint Louis is on Main Street.")
        XCTAssertEqual(n("Room No. 5"), "Room number five")
    }

    /// These crashed the app: the patterns match other scripts' digits, and Swift's Int doesn't read them.
    func testDigitsFromOtherScripts() {
        XCTAssertEqual(n("Meet at ١٢:٣٠."), "Meet at twelve thirty.")
        XCTAssertEqual(n("१२:३० and １２:３０"), "twelve thirty and twelve thirty")
        XCTAssertEqual(n("$٥٠ in ٢٠٢٤"), "fifty dollars in twenty twenty-four")
    }

    func testNumbersTooLongForInt() {
        let nines = Array(repeating: "nine", count: 20).joined(separator: " ")
        XCTAssertEqual(n("$" + String(repeating: "9", count: 20)), nines + " dollars")
        XCTAssertFalse(n(String(repeating: "9", count: 30) + "th").contains("zero"))
    }

    func testNumbersAgainstLetters() {
        XCTAssertEqual(n("5pm, 10AM, 6:30am."), "five p.m., ten a.m., six thirty a.m.")
        XCTAssertEqual(n("10km, 5.5 kg, 1 ft, 24°, 20°C"), "ten kilometers, five point five kilograms, one foot, twenty-four degrees, twenty degrees Celsius")
        XCTAssertEqual(n("the 90s and the '80s and the 1900s"), "the nineties and the eighties and the nineteen hundreds")
        XCTAssertEqual(n("MP3 and COVID19 in 3D"), "MP three and COVID nineteen in three D")
        XCTAssertEqual(n("5 in the bag, 2024 kg"), "five in the bag, two thousand twenty-four kilograms")
    }

    func testMoneyShortForms() {
        XCTAssertEqual(n("$2.5M, $10k, $3bn"), "two point five million dollars, ten thousand dollars, three billion dollars")
        XCTAssertEqual(n("-$5 or $0.99 or 50€"), "minus five dollars or ninety-nine cents or fifty euros")
    }

    func testRangesFractionsAndScores() {
        XCTAssertEqual(n("pages 3–7, 10-15 minutes, 9am-5pm"), "pages three to seven, ten to fifteen minutes, nine a.m. to five p.m.")
        XCTAssertEqual(n("3/4 cup, 1½ hours, 8/10, 24/7"), "three quarters cup, one and a half hours, eight out of ten, twenty-four seven")
        XCTAssertEqual(n("a 16:9 screen at 12:30:45"), "a sixteen to nine screen at twelve thirty forty-five")
    }

    func testPhonesDatesAndDottedNumbers() {
        XCTAssertEqual(n("Call 555-1234"), "Call five five five, one two three four")
        XCTAssertEqual(n("(555) 123-4567"), "five five five, one two three, four five six seven")
        XCTAssertEqual(n("500-1000 words"), "five hundred to one thousand words")
        XCTAssertEqual(n("2026-01-15"), "January fifteenth, twenty twenty-six")
        XCTAssertEqual(n("version 2.0.1"), "version two point zero point one")
        XCTAssertEqual(n("192.168.1.1"), "one hundred ninety-two dot one hundred sixty-eight dot one dot one")
    }

    func testMoreEverydayNumbers() {
        XCTAssertEqual(n("-10°C to 5°C"), "minus ten degrees Celsius to five degrees Celsius")
        XCTAssertEqual(n("the 1920s-1930s at 8.30 am"), "the nineteen twenties to nineteen thirties at eight thirty a.m.")
        XCTAssertEqual(n("He is 5'10\", 3x faster, 1920x1080"), "He is five foot ten, three times faster, nineteen twenty by ten eighty")
        XCTAssertEqual(n("12.05.1999, 1 000 000"), "twelve five nineteen ninety-nine, one million")
        XCTAssertEqual(n("Don't change a-b, x/y or word—word (this)."), "Don't change a-b, x/y or word—word (this).")
    }

    func testSignsAndAddresses() {
        XCTAssertEqual(n("1+1=2"), "one plus one equals two")
        XCTAssertEqual(n("C++ and R&D"), "C plus plus and R and D")
        XCTAssertEqual(n("Write to john@x.com."), "Write to john at x dot com.")
        XCTAssertEqual(n("See https://www.example.com/a_b."), "See example dot com slash a underscore b.")
        XCTAssertEqual(n("=====\n+++"), "\n+++") // a ruled line isn't read
    }

    func testShortFormsThatEndASentenceKeepTheFullStop() {
        XCTAssertEqual(n("I live on Main St. We moved."), "I live on Main Street. We moved.")
        XCTAssertEqual(n("We drove to Mount St. Helens and St. Paul."), "We drove to Mount Saint Helens and Saint Paul.")
        XCTAssertEqual(n("Cats, etc. Next day."), "Cats, et cetera. Next day.")
        XCTAssertEqual(n("At 5:00 p.m. Then we left."), "At five p.m. Then we left.")
    }

    func testPlainTextUnchanged() {
        let text = "Nothing to change here. Just words."
        XCTAssertEqual(n(text), text)
    }
}
