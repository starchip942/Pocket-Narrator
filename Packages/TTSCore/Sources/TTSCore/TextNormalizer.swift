import Foundation

/// Turns numbers, money, times and common short forms into words before reading, so every model says
/// "ten dollars" instead of "one zero dollar sign" or "Dr." as "D R". English only. Runs on the whole text
/// before it's split into parts; the Library keeps the original text.
public enum TextNormalizer {
    public static func normalize(_ text: String) -> String {
        var s = text
        s = replaceAbbreviations(s)
        s = replace(s, #"([$£€])\s?(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d{1,2}))?(?!\d)(\s?(?:million|billion|trillion)\b)?"#) { m in
            let symbol = m[1]!, whole = digits(m[2]!), cents = m[3], scale = m[4]?.trimmingCharacters(in: .whitespaces)
            let unit: (String, String) = symbol == "£" ? ("pound", "pounds") : symbol == "€" ? ("euro", "euros") : ("dollar", "dollars")
            if let scale {
                // "$2.5 million" → "two point five million dollars"
                let number = cents.map { "\(words(whole)) point \(digitWords($0))" } ?? words(whole)
                return "\(number) \(scale) \(unit.1)"
            }
            var out = "\(words(whole)) \(whole == 1 ? unit.0 : unit.1)"
            if let cents, let c = Int(cents.count == 1 ? cents + "0" : cents), c > 0 {
                out += " and \(words(c)) \(c == 1 ? "cent" : "cents")"
            }
            return out
        }
        s = replace(s, #"(\d+(?:\.\d+)?)\s?%"#) { m in "\(numberWords(m[1]!)) percent" }
        s = replace(s, #"\b(\d{1,2}):(\d{2})\s?([AaPp])\.?\s?[Mm]\.?(?=\W|$)"#) { m in
            "\(timeWords(Int(m[1]!)!, Int(m[2]!)!, oClock: false)) \(m[3]!.lowercased() == "a" ? "a m" : "p m")"
        }
        s = replace(s, #"\b(\d{1,2}):(\d{2})\b(?!:)"#) { m in
            let h = Int(m[1]!)!, min = Int(m[2]!)!
            guard h < 24, min < 60 else { return m[0]! }
            return timeWords(h, min, oClock: true)
        }
        s = replace(s, #"\b(\d+)(st|nd|rd|th)\b"#) { m in ordinalWords(Int(m[1]!) ?? 0) }
        s = replace(s, #"(?<![\d.,])\b(1[1-9]\d{2}|20\d{2})s?\b(?![.,]\d)"#) { m in
            let year = Int(m[1]!)!
            let plural = m[0]!.hasSuffix("s")
            let w = yearWords(year)
            return plural ? pluralize(w) : w
        }
        s = replace(s, #"(?<![\w.])-(\d)"#) { m in "minus \(m[1]!)" }
        s = replace(s, #"\b\d{1,3}(?:,\d{3})+(?:\.\d+)?\b|\b\d+\.\d+\b|\b\d+\b"#) { m in numberWords(m[0]!) }
        s = s.replacingOccurrences(of: " & ", with: " and ")
        return s
    }

    // MARK: Short forms

    private static let titles: [(String, String)] = [
        ("Dr", "Doctor"), ("Mr", "Mister"), ("Mrs", "Missus"), ("Ms", "Miz"), ("Prof", "Professor"),
        ("Jr", "Junior"), ("Sr", "Senior"), ("Mt", "Mount"), ("Capt", "Captain"), ("Gen", "General"),
    ]
    private static let phrases: [(String, String)] = [
        (#"\be\.g\."#, "for example"), (#"\bi\.e\."#, "that is"), (#"\betc\."#, "et cetera"),
        (#"\bvs\.?(?=\s)"#, "versus"), (#"\bapprox\."#, "approximately"),
    ]

    private static func replaceAbbreviations(_ text: String) -> String {
        var s = text
        for (short, long) in titles {
            s = replace(s, #"\b\#(short)\.(?=\s)"#) { _ in long }
        }
        // "St. Louis" → Saint, "Main St." → Street
        s = replace(s, #"\bSt\.(?=\s+[A-Z])"#) { _ in "Saint" }
        s = replace(s, #"\bSt\.(?=\s|$)"#) { _ in "Street" }
        s = replace(s, #"\bNo\.\s?(?=\d)"#) { _ in "number " }
        for (pattern, long) in phrases {
            s = replace(s, pattern, options: [.caseInsensitive]) { _ in long }
        }
        return s
    }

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

    private static func digits(_ s: String) -> Int { Int(s.replacingOccurrences(of: ",", with: "")) ?? 0 }

    // MARK: Regex helper

    /// Replaces every match; `transform` gets the capture groups (index 0 is the whole match, nil if unmatched).
    private static func replace(_ text: String, _ pattern: String, options: NSRegularExpression.Options = [],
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
