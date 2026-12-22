import XCTest
@testable import TTSCore

/// Phrases the voices used to get wrong.
final class SpokenFormsTests: XCTestCase {
    private func check(_ pairs: [(String, String)], line: UInt = #line) {
        for (written, spoken) in pairs { XCTAssertEqual(TextNormalizer.normalize(written), spoken, written, line: line) }
    }

    func testTimes() {
        check([
            ("Lunch is at 12 pm.", "Lunch is at twelve p.m."), ("Lunch is at 12PM", "Lunch is at twelve p.m."),
            ("From 10:30 to 11:45 AM EST.", "From ten thirty to eleven forty-five a.m. Eastern Time."),
            ("8 PM PST / 11 PM EST", "eight p.m. Pacific Time, eleven p.m. Eastern Time"), ("a CT scan at 10:30 GMT", "a CT scan at ten thirty G.M.T"),
        ])
    }

    func testDates() {
        check([
            ("On 12/22/2026.", "On December twenty-second, twenty twenty-six."), ("On 22/12/2026.", "On December twenty-second, twenty twenty-six."),
            ("Jan 1st, Feb. 2", "January first, February second"), ("On 3 March 2024 we met.", "On the third of March twenty twenty-four we met."),
            ("Open Mon–Fri, 9–5.", "Open Monday to Friday, nine to five."), ("Mon, Wed and Fri at 6.", "Monday, Wednesday and Friday at six."),
            ("In 1066 the war began.", "In ten sixty-six the war began."), ("I sat 5 rows back.", "I sat five rows back."),
            ("In May 5 people came.", "In May five people came."), ("It ships 12/24.", "It ships December twenty-fourth."),
            ("In 1050 cases it failed.", "In one thousand fifty cases it failed."),
        ])
    }

    func testMoneyAndMeasures() {
        check([
            ("₺189,99", "one hundred eighty-nine lira and ninety-nine kurush"), ("€1.299,99", "one thousand two hundred ninety-nine euros and ninety-nine cents"),
            ("US$40 or 5¢", "forty dollars or five cents"), ("$4.99/mo", "four dollars and ninety-nine cents per month"),
            ("3 tbsp and 1 tsp. salt", "three tablespoons and one teaspoon salt"), ("6 ft 2 in", "six foot two"), ("5m views, 5m long", "five million views, five meters long"),
            ("20 m² at 60fps", "twenty square meters at sixty frames per second"),
        ])
    }

    func testLabels() {
        check([
            ("RTX 5070 Ti", "RTX fifty seventy T.I"), ("Ryzen 7 7800X3D", "Ryzen seven seventy-eight hundred X three D"), ("1080p video", "ten eighty P video"),
            ("Room 101", "Room one oh one"), ("Error 404: not found", "Error four oh four: not found"), ("v2.0", "version two point zero"),
            ("Flight BA 249 lands.", "Flight B.A two forty-nine lands."), ("page 404", "page four hundred four"),
        ])
    }

    func testNamesTitlesAndNumerals() {
        check([
            ("Meet at 42 Maple Dr. at noon. Dr. Maple left.", "Meet at forty-two Maple Drive at noon. Doctor Maple left."),
            ("5th Ave. is long.", "fifth Avenue is long."), ("Martin Luther King Jr. spoke.", "Martin Luther King Junior spoke."),
            ("Henry VIII and World War II", "Henry the eighth and World War two"), ("Rocky III, Super Bowl LX", "Rocky three, Super Bowl sixty"),
            ("The IV drip. Malcolm X spoke.", "The IV drip. Malcolm X spoke."), ("World War I ended", "World War one ended"),
            ("Ross Stores Inc. Wednesday said", "Ross Stores Incorporated Wednesday said"), ("It's Acme Inc. The rest left.", "It's Acme Incorporated. The rest left."),
            ("Mark L. Attanasio", "Mark L. Attanasio"), ("Moscow 2 Paris St Germain 0", "Moscow two Paris St Germain zero"),
            ("beat number 8 Jan-Mike Gambill", "beat number eight Jan-Mike Gambill"),
            ("See fig. 3 and pp. 10-12.", "See figure three and pages ten to twelve."),
        ])
    }

    /// "I" is far more often the speaker than the number one.
    func testTheWordIIsNotANumeral() {
        check([
            ("The book I read was long.", "The book I read was long."), ("This is the part I like.", "This is the part I like."),
            ("The class I took and the level I reached", "The class I took and the level I reached"),
            ("I told Mary I had to go.", "I told Mary I had to go."), ("I told George I was late.", "I told George I was late."),
            ("I told Mary Jane I was late.", "I told Mary Jane I was late."),
            ("Part I of the series, then Chapter I.", "Part one of the series, then Chapter one."), ("Type I diabetes", "Type one diabetes"),
            ("King Charles I was tall. Elizabeth I ruled.", "King Charles the First was tall. Elizabeth the First ruled."),
        ])
    }

    func testFractionsAreNotDates() {
        check([
            ("Cut the price by 1/3.", "Cut the price by one third."), ("It went from 1/2 to 3/4.", "It went from one half to three quarters."),
            ("Due by 3/15.", "Due by March fifteenth."), ("We meet on 1/3.", "We meet on January third."),
        ])
    }

    func testShorthandAndMaths() {
        check([
            ("btw idk", "by the way I don't know"), ("a Q&A about C#", "a Q and A about C sharp"), ("10 - 3 = 7", "ten minus three equals seven"),
            ("5 × 5 = 25", "five times five equals twenty-five"), ("x^2", "x squared"), ("If x > 5", "If x is greater than five"),
            ("a 50-50 split", "a fifty-fifty split"),
        ])
    }

    func testPastedFormatting() {
        check([("Q3 <b>sales</b> rose, <a href=\"x\">see here</a> &amp; there", "Q three sales rose, see here and there"), ("if x < 5", "if x is less than five")])
        check([("**Bold** and *italic* and `code` and [a link](https://x.com/a)", "Bold and italic and code and a link")])
        let list = TextNormalizer.normalize("# Steps\nDo this:\n\n1. Open *Settings*\n2. Tap Wi-Fi\n\n- One\n- Two 🎉\nDone")
        XCTAssertEqual(TextChunker().chunks(for: list).map(\.text), ["Steps.", "Do this:", "one, Open Settings.", "two, Tap Wi-Fi.", "One.", "Two.", "Done"])
        let table = TextNormalizer.normalize("| Plan | Price |\n|---|---|\n| Free | $0 |")
        XCTAssertEqual(TextChunker().chunks(for: table).map(\.text), ["Plan, Price.", "Free, zero dollars."])
        // Lines of ordinary text and arithmetic aren't touched.
        check([("one line\nand the next", "one line\nand the next"), ("2 * 3 * 4", "two times three times four"), ("snake_case_name", "snake_case_name")])
    }

    func testTimeOfDayDoesntEndTheSentence() {
        XCTAssertEqual(TextChunker.sentences(in: "At nine a.m. E.S.T we start. At five p.m. Monday we stop. It was five p.m. Then we left."),
                       ["At nine a.m. E.S.T we start.", "At five p.m. Monday we stop.", "It was five p.m.", "Then we left."])
    }
}

/// Words spelled one way and said two.
final class HomographTests: XCTestCase {
    private let g2p = MisakiG2P(
        gold: ["read": .byTag(["DEFAULT": "ɹˈid", "VBD": "ɹˈɛd"]), "live": .byTag(["DEFAULT": "lˈIv", "VERB": "lˈɪv"]), "lead": .simple("lˈid"),
               "used": .byTag(["DEFAULT": "jˈuzd", "VBD": "jˈust"]), "tear": .byTag(["DEFAULT": "tˈɪɹ", "VERB": "tˈɛɹ"]), "to": .simple("tˈu"),
               "record": .byTag(["DEFAULT": "ɹˈɛkəɹd", "VERB": "ɹəkˈɔɹd"]), "A": .simple("ˈA"), "U": .simple("jˈu"), "S": .simple("ˈɛs"), "wind": .simple("wˈɪnd")],
        silver: [:], extras: ["kevin": "kˈɛvɪn", "microsoft": "mˈIkɹəsˌɔft", "jpeg": "ʤˈApˌɛɡ"])

    private func said(_ text: String, _ word: String) -> String? {
        let tokens = MisakiG2P.tokenize(text)
        guard let i = tokens.firstIndex(where: { MisakiG2P.plain($0) == word }) else { return nil }
        return g2p.tokenSounds(text, tags: nil, fallback: { _ in "x" }).1[i]
    }

    func testReadLiveLeadUsedTear() {
        for (text, word, sounds) in [
            ("I read it yesterday", "read", "ɹˈɛd"), ("I'll read it now", "read", "ɹˈid"), ("have you read it", "read", "ɹˈɛd"), ("I read every day", "read", "ɹˈid"),
            ("I live here", "live", "lˈɪv"), ("live music tonight", "live", "lˈIv"), ("a lead pipe", "lead", "lˈɛd"), ("lead the way", "lead", "lˈid"),
            ("It is used to make bread", "used", "jˈuzd"), ("I'm used to it", "used", "jˈust"), ("she used to sing", "used", "jˈust"),
            ("don't tear it", "tear", "tˈɛɹ"), ("a tear in her eye", "tear", "tˈɪɹ"), ("they will record it", "record", "ɹəkˈɔɹd"), ("the record", "record", "ɹˈɛkəɹd"),
            ("wind it up", "wind", "wˈInd"), ("the wind blew", "wind", "wˈɪnd"),
        ] { XCTAssertEqual(said(text, word), sounds, text) }
    }

    func testReadAndCloseAfterLetAndAdverbs() {
        for (text, word, sounds) in [
            ("Let me read this to you", "read", "ɹˈid"), ("it helps them read faster", "read", "ɹˈid"), ("Please carefully read the rules", "read", "ɹˈid"),
            ("you can easily read it", "read", "ɹˈid"), ("Carefully read the rules", "read", "ɹˈid"), ("Dad quickly read the letter", "read", "ɹˈɛd"),
            ("Let me close the door", "close", "klˈOz"), ("hold me close", "close", "klˈOs"),
        ] { XCTAssertEqual(said(text, word), sounds, text) }
    }

    func testInitialsAndEverydayNames() {
        XCTAssertEqual(said("the US is large", "us"), "jˌuˈɛs")
        XCTAssertEqual(said("vitamin A", "a"), "ˈA")
        XCTAssertEqual(said("Kevin's car", "kevin's"), "kˈɛvɪnz")
        XCTAssertEqual(said("MICROSOFT", "microsoft"), "mˈIkɹəsˌɔft")
        XCTAssertEqual(said("a JPEG file", "jpeg"), "ʤˈApˌɛɡ")
    }
}
