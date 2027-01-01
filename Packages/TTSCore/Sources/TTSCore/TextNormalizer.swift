import Foundation

/// Turns numbers, money, times and common short forms into words before reading, so every model says
/// "ten dollars" instead of "one zero dollar sign" or "Dr." as "D R". English only. Runs on the whole text
/// before it's split into parts; the Library keeps the original text.
public enum TextNormalizer {
    /// Long texts go through in blocks: the patterns below can take time that grows with the square of the length on odd
    /// text, and between blocks a stopped reading ends right away (what's returned then is unfinished).
    public static func normalize(_ text: String) -> String {
        var out = ""
        for block in blocks(of: tidied(text)) {
            if Task.isCancelled { break }
            out += normalizeBlock(block)
        }
        return out
    }

    /// Runs of spaces become one, runs of blank lines one blank line, and long rows of one sign ("----------") are cut short.
    /// None of them is ever said, and thousands of them froze the patterns.
    static func tidied(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var spaces = false, newlines = 0, run = 0
        var last: Unicode.Scalar?
        var afterReturn = false
        for u in text.unicodeScalars {
            if u == "\n", afterReturn { afterReturn = false; continue } // Windows line ends
            afterReturn = u == "\r"
            switch u {
            case "\n", "\r", "\u{2028}":
                newlines += 1; spaces = false
            case "\u{2029}":
                newlines += 2; spaces = false
            case _ where u.properties.isWhitespace && u != "\u{0B}" && u != "\u{0C}" && u != "\u{85}":
                spaces = true
            default:
                if newlines > 0 { out.append(contentsOf: newlines > 1 ? "\n\n".unicodeScalars : "\n".unicodeScalars); last = nil }
                else if spaces { out.append(" "); last = nil }
                spaces = false; newlines = 0
                run = u == last ? run + 1 : 1
                last = u
                if run > maxSignRun, isSign(u) { continue }
                out.append(u)
            }
        }
        if newlines > 0 { out.append("\n") } else if spaces { out.append(" ") }
        return String(out)
    }

    private static let maxSignRun = 12
    private static func isSign(_ u: Unicode.Scalar) -> Bool {
        switch u.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation, .finalPunctuation,
             .otherPunctuation, .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol: return true
        default: return false
        }
    }

    /// Cuts a long text at blank lines, else at line ends, else after a sentence, else at a space. Joined, they are the text.
    static func blocks(of text: String, target: Int = 2_000, limit: Int = 4_000) -> [Substring] {
        var blocks: [Substring] = []
        var rest = text[...]
        while let end = rest.index(rest.startIndex, offsetBy: limit, limitedBy: rest.endIndex), end < rest.endIndex {
            var blank: Substring.Index?, line: Substring.Index?, sentence: Substring.Index?, space: Substring.Index?
            var before: Character = " "
            var i = rest.index(rest.startIndex, offsetBy: target)
            while i < end {
                let c = rest[i], next = rest.index(after: i)
                if c == "\n" { if before == "\n" { blank = next } else { line = next } }
                if c == " " { if TextChunker.terminators.contains(before) { sentence = next } else { space = next } }
                before = c
                i = next
            }
            let cut = blank ?? line ?? sentence ?? space ?? end
            blocks.append(rest[..<cut])
            rest = rest[cut...]
        }
        if !rest.isEmpty { blocks.append(rest) }
        return blocks
    }

    private static func normalizeBlock(_ block: Substring) -> String {
        var s = cleanMarkup(asciiDigits(String(block)))
        s = replaceShorthand(s)
        s = replaceNamesAndPlaces(s)
        s = replaceAbbreviations(s)
        s = replaceRomanNumerals(s)
        s = replaceAddresses(s)
        s = replaceMath(s)
        s = replaceLabels(s)
        s = replaceDates(s)
        s = replacePhoneNumbersAndDates(s)
        s = replaceRangesAndFractions(s)
        s = replaceMoney(s)
        s = replace(s, #"(?<![\w.])-(?=\d|\.\d)"#) { _ in "minus " }
        s = replaceTimeZones(replaceTimes(s))
        s = replaceUnits(s)
        s = replace(s, #"\b(\d+)(st|nd|rd|th)\b"#) { m in
            if let n = Int(m[1]!) { return ordinalWords(n) }
            return digitWords(String(m[1]!.dropLast())) + " " + ordinalWords(Int(m[1]!.suffix(1)) ?? 0)
        }
        // "the 90s", "'80s" → "nineties", "eighties".
        s = replace(s, #"(?<![\d.,:])(?:['’]|\b)([2-9]0)['’]?s\b"#) { m in pluralize(words(Int(m[1]!) ?? 0)) }
        s = replace(s, #"(?<![\d.,])\b(1[1-9]\d{2}|20\d{2})(['’]?s)?\b(?![.,]\d)"#) { m in
            guard let year = Int(m[1]!) else { return m[0]! }
            let w = yearWords(year)
            return m[2] == nil ? w : pluralize(w)
        }
        s = replace(s, #"\b911\b"#) { _ in "nine one one" }
        // A digit against a letter ("MP3", "COVID19", "3D"): two words, or the number would never be read.
        s = replace(s, #"(?<=[0-9])(?=[A-Za-z])|(?<=[A-Za-z])(?=[0-9])"#) { _ in " " }
        s = replace(s, #"(?<![\w.])\.(\d+)\b"#) { m in "point " + digitWords(m[1]!) } // ".5"
        s = replace(s, #"\b\d{1,3}(?:,\d{3})+(?:\.\d+)?\b|\b\d+\.\d+\b|\b\d+\b"#) { m in numberWords(m[0]!) }
        return replaceSymbols(s)
    }

    // MARK: Web and email addresses

    private static func replaceAddresses(_ text: String) -> String {
        func spoken(_ address: String) -> String {
            var out = ""
            for c in address {
                switch c {
                case ".": out += " dot "
                case "@": out += " at "
                case "/": out += " slash "
                case "_": out += " underscore "
                case "-": out += " dash "
                case "?", "=", "&", "%", "#", "+", "~", ":": out += " "
                default: out.append(c)
                }
            }
            return out.split(separator: " ").joined(separator: " ")
        }
        var s = replace(text, #"\b[\w.+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b"#) { m in spoken(m[0]!) }
        let domain = #"(?:[A-Za-z0-9-]+\.)+(?:com|org|net|edu|gov|io|co|app|dev|ai|tv|uk)\b"#
        s = replace(s, #"(?<![\w@.])(?:https?://)(?:www\.)?([A-Za-z0-9][^\s<>"”)\]]*[A-Za-z0-9])/?"#) { m in spoken(m[1]!) }
        s = replace(s, #"(?<![\w@.])(?:www\.)?("# + domain + #"(?:/[\w./?=&%#~+-]*[\w])?)/?(?![\w@])"#) { m in spoken(m[1]!) }
        return s
    }

    // MARK: Phone numbers, dates and dotted numbers

    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
                                 "October", "November", "December"]

    private static func replacePhoneNumbersAndDates(_ text: String) -> String {
        // Digit by digit, with a short pause between the groups.
        func groups(_ parts: [String?]) -> String { parts.compactMap { $0 }.map(digitWords).joined(separator: ", ") }
        var s = replace(text, #"(?<![\w+])\+(\d{1,3}(?:[ .-]?\(?\d{2,4}\)?){2,5})(?![\w-])"#) { m in
            "plus " + groups(m[1]!.split(whereSeparator: { !$0.isNumber }).map(String.init))
        }
        s = replace(s, #"(?<![\w.,$£€₺¥₹₩-])(?:(\d)[-. ])?(?:\((\d{3})\)\s?|(\d{3})[-. ])(\d{3})[-. ](\d{4})(?![\w-]|[.,]\d)"#) { m in
            groups([m[1], m[2] ?? m[3], m[4], m[5]])
        }
        s = replace(s, #"(?<![\w.,$£€₺¥₹₩/-])(\d{3})-(\d{4})(?![\w/-]|[.,]\d)"#) { m in
            // "500-1000 words" is a range; "555-1234" is a phone number.
            m[1]!.hasSuffix("0") && m[2]!.hasSuffix("0") ? m[0]! : groups([m[1], m[2]])
        }
        s = replace(s, #"(?<![\w.,-])(\d{4})-(\d{2})-(\d{2})(?![\w-])"#) { m in // 2026-01-15
            guard let y = Int(m[1]!), let mo = Int(m[2]!), let d = Int(m[3]!), (1100...2099).contains(y),
                  (1...12).contains(mo), (1...31).contains(d) else { return m[0]! }
            return "\(months[mo - 1]) \(ordinalWords(d)), \(yearWords(y))"
        }
        s = replace(s, #"(?<![\d.,])(?<!\d )\b\d{1,3}(?: \d{3}){2,}\b(?! ?\d)"#) { m in m[0]!.replacingOccurrences(of: " ", with: "") } // 1 000 000
        // Versions and network addresses ("2.0.1", "192.168.1.1").
        s = replace(s, #"(?<![\d.])\d+(?:\.\d+){2,}(?!\d)"#) { m in
            let parts = m[0]!.split(separator: ".").map(String.init)
            // "1.000.000": dots between thousands.
            if parts[0].count <= 3, parts.dropFirst().allSatisfy({ $0.count == 3 }), parts.last == "000" {
                return numberWords(parts.joined())
            }
            if parts.count == 3, parts[2].count == 4, let d = Int(parts[0]), let mo = Int(parts[1]), let y = Int(parts[2]),
               d <= 31, mo <= 31, (1100...2099).contains(y) { // 12.05.1999
                return "\(words(d)) \(words(mo)) \(yearWords(y))"
            }
            return parts.map(numberWords).joined(separator: parts.count == 4 ? " dot " : " point ")
        }
        return s
    }

    // MARK: Ranges and fractions

    private static let fractionCharacters: [Character: String] = [
        "½": "1/2", "⅓": "1/3", "⅔": "2/3", "¼": "1/4", "¾": "3/4", "⅕": "1/5", "⅖": "2/5", "⅗": "3/5", "⅘": "4/5",
        "⅙": "1/6", "⅚": "5/6", "⅛": "1/8", "⅜": "3/8", "⅝": "5/8", "⅞": "7/8",
    ]

    private static func replaceRangesAndFractions(_ text: String) -> String {
        var s = text
        if s.contains(where: { fractionCharacters[$0] != nil }) {
            var out = ""
            for c in s {
                guard let f = fractionCharacters[c] else { out.append(c); continue }
                if out.last?.isNumber == true { out.append(" ") }
                out += f
            }
            s = out
        }
        s = replace(s, #"\b24/7\b"#) { _ in "twenty-four seven" }
        // "1 1/2", "3/4", and scores out of 10 or 100. Not dates ("1/2/2026", "9/11").
        s = replace(s, #"(?<![\w./,-])(?:(\d+)\s)?(\d{1,3})/(\d{1,3})(?![\w/]|[.,]\d)"#) { m in
            guard let a = Int(m[2]!), let b = Int(m[3]!), a > 0 else { return m[0]! }
            let whole = m[1].map { numberWords($0) + " and " } ?? ""
            if a < b, let name = [2: ("half", "halves"), 3: ("third", "thirds"), 4: ("quarter", "quarters"), 5: ("fifth", "fifths"),
                                  6: ("sixth", "sixths"), 8: ("eighth", "eighths"), 16: ("sixteenth", "sixteenths")][b] {
                if !whole.isEmpty { return whole + (a == 1 ? (b == 8 ? "an " : "a ") + name.0 : words(a) + " " + name.1) }
                return words(a) + " " + (a == 1 ? name.0 : name.1)
            }
            if a <= b, b == 10 || b == 100, m[1] == nil { return "\(words(a)) out of \(words(b))" }
            return m[0]!
        }
        // "9am-5pm", "9:30–10:30", then plain numbers: "3–7", "10-15 minutes", "1990-2000". Not "1-2-3".
        s = replace(s, #"(?<=\d0)(s)[-–—](?=\d)"#) { _ in "s to " } // "1920s-1930s"
        s = replace(s, #"(?<=\d)(\s?(?:[AaPp]\.?[Mm]\.?|%))\s?[-–—]\s?(?=[$£€₺¥₹₩]?\d)"#) { m in m[1]! + " to " }
        s = replace(s, #"(\b\d{1,2}:\d{2})\s?[-–—]\s?(?=\d{1,2}(?::\d{2}|\s?[AaPp]\.?[Mm]))"#) { m in m[1]! + " to " }
        s = replace(s, #"(?<![\w/:–—-]|\d[.,])(\d+(?:[.,]\d+)*[KkMB]?)(?:-|\s?[–—]\s?)(?=[$£€₺¥₹₩]?\d+(?:[.,]\d+)*(?![\d/:]|[-–—]\d))"#) { m in
            m[1]! + " to "
        }
        return s
    }

    // MARK: Money

    private static let scaleNames = ["k": "thousand", "K": "thousand", "m": "million", "M": "million", "b": "billion",
                                     "B": "billion", "bn": "billion", "Bn": "billion", "BN": "billion", "tn": "trillion", "T": "trillion"]

    private static let currencies = ["$": ("dollar", "dollars"), "£": ("pound", "pounds"), "€": ("euro", "euros"), "₺": ("lira", "lira"),
                                     "¥": ("yen", "yen"), "₹": ("rupee", "rupees"), "₩": ("won", "won")]
    private static let coins = ["£": ("penny", "pence"), "₺": ("kurush", "kurush"), "₹": ("paisa", "paise")]

    private static func replaceMoney(_ text: String) -> String {
        // "US$40", "40 USD", "189,99 TL" (a decimal comma), "€1.299,99", "5¢".
        var s = replace(text, #"\b(?:USD?|CAD?|AUD?|NZD?|HKD?)\$(?=\d)"#) { _ in "$" }
        s = replace(s, #"(?<![\w.,])(\d{1,3}(?:\.\d{3})+|\d+),(\d{2})\s?(TL|TRY|₺|€|EUR)(?!\w)"#) { m in
            m[1]!.replacingOccurrences(of: ".", with: "") + "." + m[2]! + " " + m[3]!
        }
        s = replace(s, #"([₺€])\s?(\d{1,3}(?:\.\d{3})+|\d+),(\d{2})(?!\d)"#) { m in m[1]! + m[2]!.replacingOccurrences(of: ".", with: "") + "." + m[3]! }
        let codes = ["TL": "₺", "TRY": "₺", "USD": "$", "EUR": "€", "GBP": "£", "JPY": "¥", "INR": "₹"]
        s = replace(s, #"(?<![\w.,$£€₺¥₹₩])(\d+(?:[.,]\d+)*)\s?(TL|TRY|USD|EUR|GBP|JPY|INR)\b"#) { m in codes[m[2]!]! + m[1]! }
        s = replace(s, #"\b(TRY|USD|EUR|GBP|JPY|INR)\s?(?=\d)"#) { m in codes[m[1]!]! }
        s = replace(s, #"(?<![\w.,])(\d+)\s?¢"#) { m in "\(words(Int(m[1]!) ?? 0)) \(m[1] == "1" ? "cent" : "cents")" }
        // "50 €", "50€" → "€50".
        s = replace(s, #"(?<![\w.,$£€₺¥₹₩])(\d+(?:[.,]\d+)*)\s?([€£₺¥₹₩])(?!\s?\d)"#) { m in m[2]! + m[1]! }
        s = replace(s, #"(?<![\w])(-)?([$£€₺¥₹₩])\s?(-)?(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d+))?(?:\s?(thousand|million|billion|trillion)\b|(bn|Bn|BN|tn|[kKmMbBT])\b)?"#) { m in
            let minus = m[1] != nil || m[3] != nil ? "minus " : ""
            let symbol = m[2]!, whole = digits(m[4]!), decimals = m[5]
            // Too long for a number: read it digit by digit.
            let wholeWords = whole.map(words) ?? digitWords(m[4]!)
            let unit = currencies[symbol] ?? ("dollar", "dollars")
            let coin = coins[symbol] ?? ("cent", "cents")
            if let scale = m[6] ?? m[7].flatMap({ scaleNames[$0] }) {
                // "$2.5 million", "$2.5M" → "two point five million dollars"
                return "\(minus)\(wholeWords)\(decimals.map { " point " + digitWords($0) } ?? "") \(scale) \(unit.1)"
            }
            if let decimals, decimals.count > 2 { return "\(minus)\(wholeWords) point \(digitWords(decimals)) \(unit.1)" }
            let cents = decimals.flatMap { Int($0.count == 1 ? $0 + "0" : $0) } ?? 0
            let centWords = "\(words(cents)) \(cents == 1 ? coin.0 : coin.1)"
            if whole == 0, cents > 0 { return minus + centWords }
            return "\(minus)\(wholeWords) \(whole == 1 ? unit.0 : unit.1)" + (cents > 0 ? " and " + centWords : "")
        }
        return s
    }

    // MARK: Times

    private static func replaceTimes(_ text: String) -> String {
        // "9:05 pm", "6:30am", "5 p.m.", "5PM". The dots in "p.m." make the voices spell it instead of reading a word.
        var s = replace(text, #"(?<![\w:.,])(\d{1,2})(?:[:.](\d{2}))?\s?([AaPp])(?:\.\s?[Mm]\b\.?|[Mm]\b)"#) { m in
            guard let h = Int(m[1]!), let min = Int(m[2] ?? "0"), h < 24, min < 60, m[2] != nil || (1...12).contains(h) else {
                return m[0]!
            }
            return "\(timeWords(h, min, oClock: false)) \(m[3]!.lowercased()).m."
        }
        // The full stop after "6:30am." is already there.
        s = s.replacingOccurrences(of: ".m..", with: ".m.")
        // "12:30:45", then plain clock times, then ratios ("16:9").
        s = replace(s, #"(?<![\w:.,])(\d{1,2}):(\d{2}):(\d{2})\b(?![:.]?\d)"#) { m in
            m[1...3].compactMap { Int($0 ?? "") }.map(words).joined(separator: " ")
        }
        s = replace(s, #"(?<![\w:.,])(\d{1,2}):(\d{2})\b(?![:.]?\d)"#) { m in
            guard let h = Int(m[1]!), let min = Int(m[2]!), h < 24, min < 60 else { return m[0]! }
            return timeWords(h, min, oClock: true)
        }
        return replace(s, #"(?<![\w:.,])(\d{1,3}):(\d{1,3})\b(?![:.]?\d)"#) { m in "\(m[1]!) to \(m[2]!)" }
    }

    // MARK: Units

    /// Short form → (one, several). Read after a number, with or without a space.
    private static let units: [String: (String, String)] = [
        "km/h": ("kilometer per hour", "kilometers per hour"), "kph": ("kilometer per hour", "kilometers per hour"),
        "mph": ("mile per hour", "miles per hour"), "km": ("kilometer", "kilometers"), "cm": ("centimeter", "centimeters"),
        "mm": ("millimeter", "millimeters"), "kg": ("kilogram", "kilograms"), "mg": ("milligram", "milligrams"),
        "ml": ("milliliter", "milliliters"), "mL": ("milliliter", "milliliters"), "lb": ("pound", "pounds"), "lbs": ("pound", "pounds"),
        "oz": ("ounce", "ounces"), "ft": ("foot", "feet"), "kHz": ("kilohertz", "kilohertz"), "Hz": ("hertz", "hertz"),
        "MHz": ("megahertz", "megahertz"), "GHz": ("gigahertz", "gigahertz"), "KB": ("kilobyte", "kilobytes"),
        "MB": ("megabyte", "megabytes"), "GB": ("gigabyte", "gigabytes"), "TB": ("terabyte", "terabytes"),
        "hr": ("hour", "hours"), "hrs": ("hour", "hours"), "min": ("minute", "minutes"), "mins": ("minute", "minutes"),
        "sec": ("second", "seconds"), "secs": ("second", "seconds"), "kcal": ("kilocalorie", "kilocalories"),
        "tbsp": ("tablespoon", "tablespoons"), "tsp": ("teaspoon", "teaspoons"), "fps": ("frame per second", "frames per second"),
        "FPS": ("frame per second", "frames per second"), "Mbps": ("megabit per second", "megabits per second"),
        "Gbps": ("gigabit per second", "gigabits per second"), "MB/s": ("megabyte per second", "megabytes per second"),
        "GB/s": ("gigabyte per second", "gigabytes per second"), "m/s": ("meter per second", "meters per second"),
        "kW": ("kilowatt", "kilowatts"), "kWh": ("kilowatt hour", "kilowatt hours"), "mAh": ("milliamp hour", "milliamp hours"),
        "TWh": ("terawatt hour", "terawatt hours"), "MW": ("megawatt", "megawatts"), "GW": ("gigawatt", "gigawatts"),
        "dB": ("decibel", "decibels"), "ms": ("millisecond", "milliseconds"), "μm": ("micrometer", "micrometers"),
        "µm": ("micrometer", "micrometers"), "nm": ("nanometer", "nanometers"), "yrs": ("year", "years"), "yr": ("year", "years"),
        "wks": ("week", "weeks"), "wk": ("week", "weeks"), "yds": ("yard", "yards"), "yd": ("yard", "yards"), "mi": ("mile", "miles"),
        "psi": ("P.S.I", "P.S.I"), "rpm": ("R.P.M", "R.P.M"), "RPM": ("R.P.M", "R.P.M"), "mpg": ("mile per gallon", "miles per gallon"),
        "gal": ("gallon", "gallons"), "qt": ("quart", "quarts"), "pt": ("point", "points"), "pts": ("point", "points"),
        "hp": ("horsepower", "horsepower"), "sq ft": ("square foot", "square feet"), "sq. ft.": ("square foot", "square feet"),
        "fl oz": ("fluid ounce", "fluid ounces"), "m": ("meter", "meters"), "g": ("gram", "grams"),
        "°C": ("degree Celsius", "degrees Celsius"), "°F": ("degree Fahrenheit", "degrees Fahrenheit"), "°": ("degree", "degrees"),
    ]
    /// These are also words or names when they stand alone, so only right against the number ("5m", not "5 m").
    private static let attachedUnits: [String: (String, String)] = [
        "h": ("hour", "hours"), "W": ("watt", "watts"), "V": ("volt", "volts"), "L": ("liter", "liters"),
        "k": ("thousand", "thousand"), "K": ("thousand", "thousand"), "M": ("million", "million"), "B": ("billion", "billion"),
    ]

    private static func replaceUnits(_ text: String) -> String {
        let number = #"(?<![\w.,])(\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:\.\d+)?)"#
        func alternatives(_ d: [String: (String, String)]) -> String {
            d.keys.sorted { ($0.count, $0) > ($1.count, $1) }.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        }
        var s = replace(text, #"(?<![\w.])([3-8])['’]\s?(\d{1,2})(?:["”]|(?!\w))"#) { m in "\(m[1]!) foot \(m[2]!)" } // 5'10"
        // "6 ft 2 in", "6ft2".
        s = replace(s, #"(?<![\w.,])(\d)\s?ft\.?\s?(\d{1,2})(?:\s?in\b\.?|(?!\w))"#) { m in "\(words(Int(m[1]!)!)) foot \(words(Int(m[2]!)!))" }
        s = replaceShortMinutes(s)
        // "5m views" is five million; "5m" alone is five meters.
        s = replace(s, #"(?<=\d)m(?=\s+(?:views|people|users|followers|subscribers|subs|downloads|dollars|copies|customers|players|streams|plays|likes|fans|jobs|homes|members|viewers|visitors|units)\b)"#) { _ in "M" }
        // "6-8 hrs", "5-min break".
        s = replace(s, #"(?<=\d)-(?=(?:min|sec|hr|lb|kg|km|cm|mm|ft|mph|oz|GB|TB|MB|yr|m)\b)"#) { _ in " " }
        s = replace(s, #"(?<=\d)\s?[x×]\s?(?=\d)"#) { _ in " by " } // 1920x1080
        s = replace(s, #"(?<=\d)x\b"#) { _ in " times" } // 3x faster
        s = replace(s, number + #"\s?%"#) { m in "\(numberWords(m[1]!)) percent" }
        s = replace(s, number + #"\s?("# + alternatives(units) + #")(?![\w/])(?:\.(?=\s+[a-z0-9(]))?"#) { m in
            let unit = units[m[2]!]!
            return "\(numberWords(m[1]!)) \(m[1]! == "1" ? unit.0 : unit.1)"
        }
        s = replace(s, number + "(" + alternatives(attachedUnits) + #")\b"#) { m in
            if m[2] == "K", m[1] == "4" || m[1] == "8" { return "\(numberWords(m[1]!)) K" } // 4K video
            let unit = attachedUnits[m[2]!]!
            return "\(numberWords(m[1]!)) \(m[1]! == "1" ? unit.0 : unit.1)"
        }
        return s
    }

    /// "1h 30m", "Bake for 45m", "a 5m break": minutes. Any other "45m" is meters ("ran for 45m", "45m deep").
    private static func replaceShortMinutes(_ text: String) -> String {
        guard text.contains("m") else { return text }
        var s = replace(text, #"\b(\d{1,3})\s?h(?:rs?)?\s?(\d{1,2})m\b"#) { m in "\(m[1]!)h \(m[2]!) min" }
        s = replace(s, #"(?<![\w.,])(\d{1,3})m(?=\s+(?:ago|later|left|remaining|break|timer|nap|meeting|call|delay|session|workout|video|episode|read|early|late)\b)"#) { m in
            m[1]! + " min"
        }
        let distance = #"\b(?:run|ran|runs|running|swim|swam|swims|swimming|walk|walks|walked|walking|sprint\w*|jog\w*|drive|drives|drove|row|rowed|crawl\w*|climb\w*|fell|falls?|dives?|dived|dove|jump\w*|threw|throws?|stretch\w*|extend\w*|continue\w*|tunnel\w*|race\w*|follow\w*|ahead|track|road|path|trail|wall|fence)\b"#
        return replace(s, #"([^.!?\n]{0,80}\bfor (?:about |around |another |up to |only |just |at least )?)(\d{1,3})m\b(?!\s+(?:in|of|along|down|up|across|deep|high|wide|long|from|to the)\b)"#) { m in
            guard let n = Int(m[2]!), n % 5 == 0 || n < 5, n <= 120,
                  m[1]!.range(of: distance, options: [.regularExpression, .caseInsensitive]) == nil else { return m[0]! }
            return m[1]! + m[2]! + " min"
        }
    }

    // MARK: Symbols

    /// Signs the voices would silently skip. Runs of the same sign ("=====", "+++") are decoration and stay as they are.
    private static func replaceSymbols(_ text: String) -> String {
        var s = replace(text, #"\bAT&T\b"#) { _ in "A.T. and T" }
        s = replace(s, #"(?<=\w)&(?=\w)|(?<=\s)&(?=\s)"#) { _ in " and " }
        s = replace(s, #"(?<!\+)\+\+(?!\+)"#) { _ in " plus plus " }
        s = replace(s, #"(?<!\+)\+(?!\+)"#) { _ in " plus " }
        s = replace(s, #"(?<![=<>!])=(?!=)"#) { _ in " equals " }
        s = replace(s, #"(?<!@)@(?!@)"#) { _ in " at " }
        s = replace(s, "×") { _ in " times " }
        s = replace(s, "÷") { _ in " divided by " }
        s = replace(s, "°") { _ in " degrees " }
        guard s != text else { return text }
        s = replace(s, #"[ \t]{2,}"#) { _ in " " }
        return replace(s, #" (?=[.,;:!?)])"#) { _ in "" }
    }

    // MARK: Short forms

    private static let titles: [(String, String)] = [
        ("Dr", "Doctor"), ("Mr", "Mister"), ("Mrs", "Missus"), ("Ms", "Miz"), ("Prof", "Professor"),
        ("Jr", "Junior"), ("Sr", "Senior"), ("Mt", "Mount"), ("Capt", "Captain"), ("Gen", "General"),
    ]
    private static let phrases: [(String, String)] = [
        (#"\be\.g\."#, "for example"), (#"\bi\.e\."#, "that is"), (#"\b[Ee]tc\."#, "et cetera"),
        (#"\bvs\.?(?=\s)"#, "versus"), (#"\bapprox\."#, "approximately"),
    ]

    private static func replaceAbbreviations(_ text: String) -> String {
        var s = text
        for (short, long) in titles {
            s = replace(s, #"\b\#(short)\.(?=\s)"#) { _ in long }
        }
        // "Main St. We moved." → Street, with its full stop. "St. Louis", "in St. Louis", "Mount St. Helens" → Saint.
        s = replace(s, #"(?<=[a-z0-9,] )([A-Z][a-z]+) St\.(?=\s+[A-Z])"#) { m in
            saintPlaces.contains(m[1]!) ? m[0]! : m[1]! + " Street."
        }
        s = replace(s, #"\bSt\.(?=\s+[A-Z])"#) { _ in "Saint" }
        s = replace(s, #"\bSt\.(\s*$|\s*\n)?"#) { m in m[1].map { "Street." + $0 } ?? "Street" }
        s = replace(s, #"\bNo\.\s?(?=\d)|(?<![\w&])#(?=\d)"#) { _ in "number " }
        s = replace(s, #"(?<![\w~])~\s?(?=[$£€₺¥₹₩]?\d)"#) { _ in "about " }
        for (pattern, long) in phrases {
            // A short form that ends the sentence keeps the full stop.
            s = replace(s, pattern + #"(?=(\s+[A-Z]|\s*$)?)"#, options: long == "et cetera" ? [] : [.caseInsensitive]) { m in
                long == "et cetera" && m[1] != nil ? long + "." : long
            }
        }
        return s
    }

    private static let saintPlaces: Set<String> = ["In", "At", "To", "From", "Of", "And", "The", "Mount", "Port", "Fort", "East", "West",
                                                   "North", "South", "Saint", "Lake", "Visit", "Near", "Cape"]

    // MARK: Numbers to words

    private static let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                               "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
                               "eighteen", "nineteen"]
    private static let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
    private static let scales = [(1_000_000_000_000, "trillion"), (1_000_000_000, "billion"), (1_000_000, "million"),
                                 (1_000, "thousand")]

    /// 1234 → "one thousand two hundred thirty-four".
    public static func words(_ n: Int) -> String {
        if n < 0 { return "minus " + words(-n) }
        if n < 20 { return ones[n] }
        if n < 100 { return tens[n / 10] + (n % 10 == 0 ? "" : "-" + ones[n % 10]) }
        if n < 1000 { return ones[n / 100] + " hundred" + (n % 100 == 0 ? "" : " " + words(n % 100)) }
        for (value, name) in scales where n >= value {
            return words(n / value) + " " + name + (n % value == 0 ? "" : " " + words(n % value))
        }
        return String(n)
    }

    /// "12,500" → "twelve thousand five hundred", "3.14" → "three point one four". Very long digit runs
    /// (phone or account numbers) are read digit by digit.
    static func numberWords(_ raw: String) -> String {
        let parts = raw.split(separator: ".", maxSplits: 1).map(String.init)
        let wholeDigits = parts[0].replacingOccurrences(of: ",", with: "")
        guard wholeDigits.count <= 15, let whole = Int(wholeDigits) else { return digitWords(wholeDigits) }
        if wholeDigits.count > 1, wholeDigits.hasPrefix("0") { return digitWords(wholeDigits) } // "007"
        var out = words(whole)
        if parts.count == 2 { out += " point " + digitWords(parts[1]) }
        return out
    }

    static func digitWords(_ digits: String) -> String {
        digits.compactMap { $0.wholeNumberValue }.map { ones[$0] }.joined(separator: " ")
    }

    static func ordinalWords(_ n: Int) -> String {
        let cardinal = words(n)
        let irregular = ["one": "first", "two": "second", "three": "third", "five": "fifth", "eight": "eighth",
                         "nine": "ninth", "twelve": "twelfth"]
        // Change only the last word ("twenty-one" → "twenty-first").
        let separators = CharacterSet(charactersIn: " -")
        guard let range = cardinal.rangeOfCharacter(from: separators, options: .backwards) else {
            return irregular[cardinal] ?? ordinalSuffix(cardinal)
        }
        let head = cardinal[..<range.upperBound]
        let last = String(cardinal[range.upperBound...])
        return String(head) + (irregular[last] ?? ordinalSuffix(last))
    }

    private static func ordinalSuffix(_ word: String) -> String {
        word.hasSuffix("y") ? String(word.dropLast()) + "ieth" : word + "th"
    }

    /// 1999 → "nineteen ninety-nine", 2005 → "two thousand five", 2026 → "twenty twenty-six", 1900 → "nineteen hundred".
    static func yearWords(_ year: Int) -> String {
        if (2000...2009).contains(year) { return words(year) }
        let high = year / 100, low = year % 100
        if low == 0 { return words(high) + " hundred" }
        if low < 10 { return words(high) + " oh " + words(low) }
        return words(high) + " " + words(low)
    }

    private static func pluralize(_ w: String) -> String {
        w.hasSuffix("y") ? String(w.dropLast()) + "ies" : w + "s" // "nineties", "eighteen hundreds"
    }

    static func timeWords(_ hour: Int, _ minute: Int, oClock: Bool) -> String {
        if minute == 0 { return words(hour) + (oClock ? " o'clock" : "") }
        if minute < 10 { return words(hour) + " oh " + words(minute) }
        return words(hour) + " " + words(minute)
    }

    private static func digits(_ s: String) -> Int? { Int(s.replacingOccurrences(of: ",", with: "")) }

    /// Digits from other scripts ("١٢:٣٠", "１２") become 0-9. Patterns below match them, but Swift's `Int` doesn't
    /// read them, and neither do the voices.
    static func asciiDigits(_ text: String) -> String {
        func digit(_ s: Unicode.Scalar) -> Unicode.Scalar? {
            guard !s.isASCII, s.properties.generalCategory == .decimalNumber, let v = s.properties.numericValue,
                  (0...9).contains(v) else { return nil }
            return Unicode.Scalar(UInt8(48 + Int(v)))
        }
        guard text.unicodeScalars.contains(where: { digit($0) != nil }) else { return text }
        var out = String.UnicodeScalarView()
        for s in text.unicodeScalars { out.append(digit(s) ?? s) }
        return String(out)
    }

    // MARK: Regex helper

    /// Replaces every match; `transform` gets the capture groups (index 0 is the whole match, nil if unmatched).
    static func replace(_ text: String, _ pattern: String, options: NSRegularExpression.Options = [],
                                _ transform: ([String?]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return text }
        let ns = text as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let groups: [String?] = (0..<match.numberOfRanges).map { i in
                let r = match.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            result += transform(groups)
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
    }
}
