import Foundation

/// The parts of TextNormalizer that turn written short forms into the words a person would say: pasted formatting,
/// dates, time zones, streets, titles, Roman numerals, model numbers, chat shorthand and maths signs.
/// Every rule here came from a phrase the voices got wrong (Tests/TTSCoreTests/SpokenFormsTests.swift).
extension TextNormalizer {
    // MARK: Pasted formatting

    /// Markdown, bullets, emoji and invisible characters. Voices skip or stumble over them, and list items and
    /// headings without a full stop would run into the next line.
    static func cleanMarkup(_ text: String) -> String {
        var s = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        // Joined letters ("ﬁ" from PDFs), odd spaces, invisible characters.
        for (from, to) in [("ﬁ", "fi"), ("ﬂ", "fl"), ("ﬀ", "ff"), ("ﬃ", "ffi"), ("ﬄ", "ffl"), ("\u{00A0}", " "), ("\u{202F}", " "),
                           ("\u{2009}", " "), ("\u{2007}", " "), ("\u{2011}", "-"), ("\u{2010}", "-"), ("\u{2212}", "-"),
                           ("\u{2028}", "\n"), ("\u{2029}", "\n\n"), ("\u{FF0C}", ", ")] where s.contains(from) {
            s = s.replacingOccurrences(of: from, with: to)
        }
        if s.unicodeScalars.contains(where: isSilent) {
            var out = String.UnicodeScalarView()
            var gap = false
            for u in s.unicodeScalars {
                if isSilent(u) { gap = gap || u.properties.isEmojiPresentation || u.properties.isEmoji; continue }
                if gap, let last = out.last, !last.properties.isWhitespace, !u.properties.isWhitespace, u.properties.isAlphabetic { out.append(" ") }
                gap = false
                out.append(u)
            }
            s = String(out)
        }
        if s.contains("<") || s.contains("&") {
            s = replace(s, #"</?(?:br|p|div|li|tr|h[1-6]|blockquote)\b[^<>\n]{0,300}>"#, options: [.caseInsensitive]) { _ in "\n" }
            s = replace(s, #"</?(?:a|b|i|u|em|strong|span|ul|ol|table|td|th|img|font|sup|sub|code|pre|hr|small|mark|tbody|thead)(?:\s[^<>\n]{0,600})?/?>"#, options: [.caseInsensitive]) { _ in "" }
            for (entity, sign) in [("&nbsp;", " "), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] {
                s = s.replacingOccurrences(of: entity, with: sign)
            }
        }
        guard s.contains(where: { "*_`#>|[•·‣▪◦●○■–-~".contains($0) }) || s.contains("\n") else { return s }

        s = replace(s, #"!?\[([^\]\n]+)\]\((?:[^()\s]|\([^()\s]*\))+\)"#) { m in m[1]! } // [words](link)
        s = replace(s, #"(?m)^\s*(?:```|~~~).*$"#) { _ in "" } // code fences
        s = replace(s, #"`([^`\n]+)`"#) { m in m[1]! }
        s = replace(s, #"(?m)^\s*(?:[-*_=]\s?){3,}\s*$"#) { _ in "" } // ruled lines
        s = replace(s, #"(\*\*\*|\*\*|__|~~)(?=\S)([^\n]+?)(?<=\S)\1"#) { m in m[2]! } // **bold**
        s = replace(s, #"(?<![\w*])\*(?=[^\s*])([^*\n]+?)(?<=[^\s*])\*(?![\w*])"#) { m in m[1]! } // *italic*
        s = replace(s, #"(?<![\w_])_(?=[^\s_])([^_\n]+?)(?<=[^\s_])_(?![\w_])"#) { m in m[1]! }

        let lines = s.components(separatedBy: "\n")
        guard lines.count > 1 || s.first.map({ "#>-*•‣▪◦●○■|".contains($0) }) == true else { return s }
        var out: [String] = []
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            // Table rows: cells become a list. The |---|---| line goes.
            if t.count > 2, t.hasPrefix("|"), t.hasSuffix("|") {
                let cells = t.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { continue }
                out += [ended(cells.joined(separator: ", ")), ""]
                continue
            }
            // Headings, quotes, bullets, check boxes and "1." lines each stand alone.
            var item = replace(t, #"^#{1,6}\s+(.*?)\s*#*$"#) { m in m[1]! }
            let heading = item != t
            item = replace(item, #"^(?:>\s*)+"#) { _ in "" }
            let quote = !heading && item != t
            let before = item
            item = replace(item, #"^(?:[-*+•‣▪◦●○■·]|–(?=\s))\s+(?:\[[ xX]\]\s+)?(?=\S)|^[•‣▪◦●○■]\s*(?=\S)"#) { _ in "" }
            let bullet = item != before
            let numbered = !bullet && replace(item, #"^\d{1,3}[.)]\s+\S.*$"#) { _ in "" }.isEmpty && !item.isEmpty
            if heading || bullet || numbered {
                if let last = out.last, !last.isEmpty { out[out.count - 1] = ended(last) }
                // "1. Salt" → "1, Salt": the number is said, with a short pause after it.
                if numbered { item = replace(item, #"^(\d{1,3})[.)]\s+"#) { m in m[1]! + ", " } }
                out += [ended(item), ""]
            } else {
                out.append(quote ? item : line)
            }
        }
        return out.joined(separator: "\n")
    }

    /// Emoji, their joiners, and characters with no width.
    private static func isSilent(_ u: Unicode.Scalar) -> Bool {
        if u.isASCII { return u.value < 32 && u != "\n" && u != "\t" && u != "\r" }
        switch u.value {
        case 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x2064, 0xFE00...0xFE0F, 0xFEFF, 0x00AD, 0x20E3, 0xE0000...0xE007F: return true
        case 0x2190...0x21FF, 0x2122, 0x00A9, 0x00AE, 0x2030...0x205E, 0x3000...0x303F: return false
        case 0x2600...0x27BF, 0x2B00...0x2BFF, 0x1F000...0x1FAFF: return true
        default: return u.properties.isEmojiPresentation
        }
    }

    /// Adds the full stop a heading or list item leaves out.
    static func ended(_ line: String) -> String {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard let last = t.last(where: { !"\"”’')]*_".contains($0) }), last.isLetter || last.isNumber || "%$€£₺°+".contains(last) else { return t }
        return t + "."
    }

    // MARK: Dates

    static let monthNames = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
                             "October", "November", "December"]
    private static let shortMonths = ["Jan": 0, "Feb": 1, "Mar": 2, "Apr": 3, "Jun": 5, "Jul": 6, "Aug": 7, "Sep": 8, "Sept": 8,
                                      "Oct": 9, "Nov": 10, "Dec": 11]
    private static let shortDays = ["Mon": "Monday", "Tue": "Tuesday", "Tues": "Tuesday", "Wed": "Wednesday", "Weds": "Wednesday",
                                    "Thu": "Thursday", "Thur": "Thursday", "Thurs": "Thursday", "Fri": "Friday", "Sat": "Saturday",
                                    "Sun": "Sunday"]

    static func replaceDates(_ text: String) -> String {
        guard text.contains(where: { $0.isNumber || $0.isUppercase }) else { return text }
        let short = "Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sept|Sep|Oct|Nov|Dec"
        let long = monthNames.joined(separator: "|")
        let day = "Mon|Tues|Tue|Weds|Wed|Thurs|Thur|Thu|Fri|Sat|Sun"
        func month(_ s: String) -> String { shortMonths[s].map { monthNames[$0] } ?? s }
        // 12/22/2026, 22/12/2026, 12/22/26: American order unless the first number can only be a day.
        var s = replace(text, #"(?<![\w/.,-])(\d{1,2})/(\d{1,2})/(\d{4}|\d{2})(?![\w/-]|[.,]\d)"#) { m in
            guard let a = Int(m[1]!), let b = Int(m[2]!), var y = Int(m[3]!) else { return m[0]! }
            if m[3]!.count == 2 { y += y < 70 ? 2000 : 1900 }
            let (mo, d) = a > 12 ? (b, a) : (a, b)
            guard (1...12).contains(mo), (1...31).contains(d), (1100...2099).contains(y) else { return m[0]! }
            return "\(monthNames[mo - 1]) \(ordinalWords(d)), \(yearWords(y))"
        }
        // "ships 12/24", "due by 3/15".
        s = replace(s, #"(?<=\b(on|by|until|before|after|ships|due|from|starting|since) )(\d{1,2})/(\d{1,2})(?![\w/]|[.,]\d)"#) { m in
            guard let mo = Int(m[2]!), let d = Int(m[3]!), (1...12).contains(mo), (1...31).contains(d) else { return m[0]! }
            // "cut it by 1/3", "from 1/2 to 3/4": a fraction.
            if ["by", "from", "after"].contains(m[1]!), mo < d, [2, 3, 4, 5, 6, 8, 16].contains(d) { return m[0]! }
            return "\(monthNames[mo - 1]) \(ordinalWords(d))"
        }
        // "FY2026", "WWDC2025".
        s = replace(s, #"(?<=[A-Z]{2})(20[1-9]\d)\b"#) { m in " " + yearWords(Int(m[1]!) ?? 0) }
        // "Mon-Fri", "Jan–Mar", then "Tue, Dec 22", "Sat 5 pm", "on Thurs".
        s = replace(s, #"\b(\#(day))\.?\s?[-–—]\s?(\#(day))\b\.?"#) { m in "\(shortDays[m[1]!]!) to \(shortDays[m[2]!]!)" }
        s = replace(s, #"\b(\#(short))\.?\s?[-–—]\s?(\#(short))\b\.?"#) { m in "\(month(m[1]!)) to \(month(m[2]!))" }
        s = replace(s, #"\b(\#(day))\b\.?(?=,?\s+(?:\#(short)|\#(long))\b|,?\s+\d|\s+at\s+\d)"#) { m in shortDays[m[1]!]! }
        s = replace(s, #"\b(Tues|Tue|Weds|Thurs|Thur|Thu)\b\.?(?!\w)"#) { m in shortDays[m[1]!]! }
        // Lists of days: "Mon, Wed and Fri".
        for _ in 0..<2 {
            s = replace(s, #"\b(Mon|Wed|Fri|Sat|Sun)\b\.?(?=(?:,|,? (?:and|or|&)) (?:\#(day)|[A-Z][a-z]+day)\b)"#) { m in shortDays[m[1]!]! }
            s = replace(s, #"(?<=day, |day and |day or |day & |day, and |day, or )(Mon|Wed|Fri|Sat|Sun)\b"#) { m in shortDays[m[1]!]! }
        }
        s = replace(s, #"(?<=\b(?:on|On|next|last|this|every|by|until|and|or) )(Mon|Wed|Fri|Sat|Sun)\b(?=[.,;:!?)]|\s*$|\s+(?:at|and|or|night|morning|evening|afternoon)\b)"#) { m in shortDays[m[1]!]! }
        // "Dec 22", "Jan. 1st", "December 22, 2026" → "December twenty-second".
        s = replace(s, #"\b(\#(short)|\#(long))\b\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?![\w%°/:-]|[.,]\d|\s?(?:[AaPp]\.?[Mm]\b|percent|miles|people|minutes|hours|days))"#) { m in
            guard let d = Int(m[2]!), (1...31).contains(d) else { return m[0]! }
            return "\(month(m[1]!)) \(ordinalWords(d))"
        }
        // "Dec 5-10" → "December fifth to tenth".
        s = replace(s, #"\b(\#(short)|\#(long))\b\.?\s+(\d{1,2})\s?[-–—]\s?(\d{1,2})(?![\w:/-])"#) { m in
            guard let a = Int(m[2]!), let b = Int(m[3]!), a < b, b <= 31 else { return m[0]! }
            return "\(month(m[1]!)) \(ordinalWords(a)) to \(ordinalWords(b))"
        }
        // "22 December", "1st of Jan" → "the twenty-second of December".
        s = replace(s, #"(?:\b([Tt]he)\s+)?(?<![\w.,/:$£€-])(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?(\#(short)|\#(long))\b(?!-[A-Za-z])\.?(?!\s+(?:\d{1,2}\b(?!\d)))"#) { m in
            guard let d = Int(m[2]!), (1...31).contains(d) else { return m[0]! }
            return "\(m[1] ?? "the") \(ordinalWords(d)) of \(month(m[3]!))"
        }
        // "Dec 2025", "Sept. 1999", and a short month alone after "in".
        s = replace(s, #"\b(\#(short))\b\.?(?=,?\s+(?:1\d|20)\d{2}\b)"#) { m in month(m[1]!) }
        s = replace(s, #"(?<=\b(?:in|In|since|Since|by|By|until|Until|from|From|late|early|mid|last|next) )(Jan|Feb|Aug|Sept|Sep|Oct|Nov|Dec)\b\.?(?=[\s,;:!?)]|$)"#) { m in month(m[1]!) }
        // "In 1066": a year only when the words around it say so. Later years are read as years anyway.
        s = replace(s, #"(?<=\b(?:in|In|since|Since|year|circa|until|Until) )(10[1-9]\d)\b(?![.,]\d|\s+[a-z]+s\b)"#) { m in yearWords(Int(m[1]!) ?? 0) }
        return replace(s, #"\b(\d{1,4})\s?(BCE|BC|AD|CE)\b\.?(?=\W|$)"#) { m in
            let year = Int(m[1]!) ?? 0
            let y = (1100...1999).contains(year) && year % 100 != 0 ? yearWords(year) : words(year)
            return "\(y) \(spelled(m[2]!))"
        }
    }

    /// "EST" → "E.S.T": dots make every voice say the letters. No last dot, so it never looks like a sentence end.
    static func spelled(_ letters: String) -> String { letters.map(String.init).joined(separator: ".") }

    private static let zones = ["EST": "Eastern Time", "EDT": "Eastern Time", "ET": "Eastern Time", "CST": "Central Time", "CDT": "Central Time",
                                "CT": "Central Time", "MST": "Mountain Time", "MDT": "Mountain Time", "MT": "Mountain Time",
                                "PST": "Pacific Time", "PDT": "Pacific Time", "PT": "Pacific Time"]

    /// "9 a.m. EST" → "Eastern Time" (the letters run together: "E.S.T." was heard as "ESD"), "17:00 GMT" → letters.
    static func replaceTimeZones(_ text: String) -> String {
        replace(text, #"(?<=[ap]\.m\. |[ap]\.m\. \(|o'clock |o'clock \(|(?:ty|een|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve) )(EST|EDT|ET|CST|CDT|CT|MST|MDT|MT|PST|PDT|PT|GMT|UTC|BST|CET|CEST|IST|TRT|AEST|JST)\b"#) { m in
            zones[m[1]!] ?? spelled(m[1]!)
        }
    }

    // MARK: Streets, titles, companies

    /// Words that start a sentence far more often than they follow a company's name ("Acme Inc. The", but "Ross Stores Inc. Wednesday").
    private static let starters = "The|This|That|These|Those|It|Its|He|She|They|We|You|I|In|On|At|As|But|And|So|Or|If|A|An|His|Her|Our|My|Your|Their|There|Then|When|After|Before|However|For|No|Not|What|Who|Why|How|Now"

    static func replaceNamesAndPlaces(_ text: String) -> String {
        guard text.contains(where: \.isUppercase) || text.contains(".") else { return text }
        // A short form that ends its sentence keeps the full stop.
        func full(_ s: String, _ short: String, _ long: String, before: String = "", stops: Bool = true) -> String {
            replace(s, before + #"\b(?:"# + short + #")\b(\.)?(?=(\s+(?:"# + starters + #")\b|\s*$|\s*\n)?)(?!\w)"#) { m in
                long + (stops && m[1] != nil && m[2] != nil ? "." : "")
            }
        }
        var s = text
        // "42 Maple Dr." is a street; "Dr. Maple" isn't.
        s = replace(s, #"\b(\d+[A-Za-z]?\s+(?:[NSEW]\.?\s+)?(?:[A-Z][a-z]+\s+){1,3})(Dr|St|Ct|Pl|Ln|Rd|Ave|Blvd|Hwy|Pkwy|Sq)\b(\.)?(?=(\s+[A-Z]|\s*$|\s*\n)?)"#) { m in
            let names = ["Dr": "Drive", "St": "Street", "Ct": "Court", "Pl": "Place", "Ln": "Lane", "Rd": "Road", "Ave": "Avenue",
                         "Blvd": "Boulevard", "Hwy": "Highway", "Pkwy": "Parkway", "Sq": "Square"]
            // "2 Paris St Germain 0": without a dot, a name after it means it isn't a street.
            if m[3] == nil, m[4]?.contains(where: \.isUppercase) == true { return m[0]! }
            return m[1]! + names[m[2]!]! + (m[3] != nil && m[4] != nil ? "." : "")
        }
        for (a, b) in [("Ave", "Avenue"), ("Blvd", "Boulevard"), ("Rd", "Road"), ("Ln", "Lane"), ("Pkwy", "Parkway"), ("Hwy", "Highway"), ("Sq", "Square")] {
            s = full(s, a, b, before: #"(?<=[a-z0-9] )"#)
        }
        s = replace(s, #"\bHwy\.?(?=\s+\d)"#) { _ in "Highway" }
        s = replace(s, #"\bApt\.?(?=\s+[\dA-Z#])"#) { _ in "Apartment" }
        s = replace(s, #"\bFt\.\s+(?=[A-Z])"#) { _ in "Fort " }
        // Names: "Martin Luther King Jr.", "Acme Inc.", "Jones & Co."
        for (a, b) in [("Jr", "Junior"), ("Sr", "Senior"), ("Inc", "Incorporated"), ("Ltd", "Limited"), ("Corp", "Corporation"), ("Bros", "Brothers")] {
            s = full(s, a, b, before: #"(?<=[A-Za-z0-9],? )"#)
        }
        s = replace(s, #"(?<=(?:&|and) )Co\b(\.)?(?=(\s+(?:\#(starters))\b|\s*$)?)"#) { m in "Company" + (m[1] != nil && m[2] != nil ? "." : "") }
        s = replace(s, #"(?<=[a-z] )Co\.(?=(\s+(?:\#(starters))\b|\s*$|\s*\n)?)"#) { m in "Company" + (m[1] != nil ? "." : "") }
        for (a, b) in [("Sgt", "Sergeant"), ("Lt", "Lieutenant"), ("Col", "Colonel"), ("Cpl", "Corporal"), ("Maj", "Major"), ("Cmdr", "Commander"),
                       ("Rev", "Reverend"), ("Sen", "Senator"), ("Rep", "Representative"), ("Gov", "Governor"), ("Pres", "President"),
                       ("Hon", "Honorable"), ("Fr", "Father"), ("Messrs", "Messieurs")] {
            s = replace(s, #"\b\#(a)\.(?=\s+[A-Z])"#) { _ in b }
        }
        s = replace(s, #"\b(Mr|Mrs|Ms|Dr)\b(?=\s+[A-Z][a-z])"#) { m in ["Mr": "Mister", "Mrs": "Missus", "Ms": "Miz", "Dr": "Doctor"][m[1]!]! }
        s = replace(s, #"\bPh\.?\s?D\b\.?(?=(\s+[A-Z]|\s*$|\s*\n)?)"#) { m in "P.H.D" + (m[1] != nil && m[0]!.hasSuffix(".") ? "." : "") }
        // "Dept. of Energy", "Fig. 3", "pp. 10", "est. 1999".
        for (a, b) in [("Depts?", "Department"), ("[Gg]ovt", "government"), ("[Aa]ssoc", "association"), ("Univ", "University"), ("[Ii]ntl", "international"),
                       ("[Mm]gmt", "management"), ("[Mm]isc", "miscellaneous"), ("[Tt]emp", "temperature")] {
            s = replace(s, #"\b(?:\#(a))\.(?=\s+\S)"#) { _ in b }
        }
        for (a, b) in [("[Ff]igs?", "figure"), ("[Vv]ol", "volume"), ("[Cc]h", "chapter"), ("[Ss]ec", "section"), ("[Pp]g", "page"), ("[Pp]p", "pages"),
                       ("[Pp]", "page"), ("[Ee]d", "edition"), ("[Ee]p", "episode"), ("[Pp]t", "part"), ("[Ee]st", "established"), ("[Cc]a", "circa"), ("c", "circa"),
                       ("(?<=[a-z] )no", "number")] {
            s = replace(s, #"(?<![\w.])(?:\#(a))\.\s?(?=\d)"#) { m in (m[0]!.first!.isUppercase ? b.prefix(1).uppercased() + b.dropFirst() : b) + " " }
        }
        return replace(s, #"(?<![\w.])([bd])\.\s?(?=1\d{3}\b)"#) { m in m[1] == "b" ? "born " : "died " }
    }

    // MARK: Roman numerals

    static func roman(_ s: String) -> Int? {
        let v: [Character: Int] = ["I": 1, "V": 5, "X": 10, "L": 50, "C": 100, "D": 500, "M": 1000]
        var total = 0, last = 0
        for c in s.reversed() {
            guard let n = v[c] else { return nil }
            total += n < last ? -n : n
            last = max(last, n)
        }
        // Only proper spellings: "IIX" or "VV" aren't numbers.
        var n = total, out = ""
        for (value, r) in [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"), (50, "L"), (40, "XL"), (10, "X"),
                           (9, "IX"), (5, "V"), (4, "IV"), (1, "I")] { while n >= value { out += r; n -= value } }
        return out == s ? total : nil
    }

    private static let royals = "Henry|Louis|George|Charles|Elizabeth|Edward|Richard|James|William|Philip|Benedict|Pius|Paul|Napoleon|Mary|Catherine|Frederick|Peter|Alexander|Nicholas|Ivan|Leo|Francis|Ferdinand|Mehmed|Murad|Selim|Suleiman|Hamid|Bayezid|Ahmed|Mahmud|Osman|Mustafa|Ramses|Ramesses|Thutmose|Constantine|Otto|Wilhelm|Haakon|Gustav|Christian|Emmanuel|Innocent|Gregory|Clement|Urban|Darius|Xerxes|Cyrus|Ptolemy|Cleopatra|John|Robert|Harald|Umberto|Leopold|Albert|Baldwin|Justinian|Theodosius|Rudolf|Joseph|Felipe|Carlos|Juan|Alfonso|Isabella"

    static func replaceRomanNumerals(_ text: String) -> String {
        guard text.contains(where: { "IVXL".contains($0) }) else { return text }
        // "Henry VIII" → "Henry the Eighth".
        var s = replace(text, #"\b(\#(royals)) ([IVX]{2,}|V|X)\b(?!\.\w)"#) { m in
            guard let n = roman(m[2]!), n < 30 else { return m[0]! }
            return "\(m[1]!) the \(ordinalWords(n))"
        }
        s = replace(s, #"\b((?:King|Queen|Pope|Emperor|Tsar|Sultan|Prince|Elizabeth|Napoleon|Charles|Nicholas|Francis|Mary|George|James|Edward|Selim|Mehmed|Suleiman|Murad)(?: [A-Z][a-z]+)?) I(?=[,.;:!?)]|['’]s|\s+(?:of|was|and|ruled|became|died|had|is)\b|\s*$)(?=(\s+(?:was|and|had|is)\b)?)"#) { m in
            // "I told Mary I had to go": before these words it's the speaker, unless a title comes first.
            let titles = ["King", "Queen", "Pope", "Emperor", "Tsar", "Sultan", "Prince"]
            if m[2] != nil, !titles.contains(where: { m[1]!.hasPrefix($0 + " ") }) { return m[0]! }
            return titles.contains(m[1]!) ? m[0]! : m[1]! + " the First"
        }
        // "World War I", "Chapter IV", "Super Bowl LX". A lone "I" is usually the speaker ("the book I read"), so it's a
        // number only after "World War", at the end of a phrase, or before "of" and the like.
        s = replace(s, #"\b((?:[Ww]orld [Ww]ar|[Cc]hapter|[Pp]art|[Aa]ct|[Ss]cene|[Vv]olume|[Bb]ook|[Ss]ection|[Pp]hase|[Tt]ype|[Cc]lass|[Ss]uper [Bb]owl|[Ee]pisode|[Tt]itle|[Aa]rticle|[Aa]ppendix|[Ss]tage|[Ll]evel|[Rr]ound|[Ss]eason|[Tt]ier|[Gg]rade|[Uu]nit|[Ll]esson|[Ff]igure|[Tt]able|[Cc]ategory|[Ss]chedule|WrestleMania|Olympiad)s?) ([IVX]|[IVXLC]{2,})\b(?!['’.]\w)(?=([,.;:!?)]|\s*$|\s*\n|\s+(?:of|in|diabetes|errors?|collagen)\b)?)"#) { m in
            if m[2] == "I", m[3] == nil, !m[1]!.lowercased().hasPrefix("world war") { return m[0]! }
            guard let n = roman(m[2]!), n < 400 else { return m[0]! }
            return "\(m[1]!) \(words(n))"
        }
        s = replace(s, #"\bWW\s?(II|I|2|1)\b"#) { m in m[1]!.count == 2 || m[1] == "2" ? "World War two" : "World War one" }
        // "Rocky III", "Final Fantasy VII": any name, but only numerals that can't be something else.
        return replace(s, #"\b([A-Z][a-z]{2,}) (II|III|IV|VI|VII|VIII|IX|XI|XII|XIII|XIV|XV|XVI|XVII|XVIII|XIX)\b(?!['’.]\w)"#) { m in
            guard !["The", "This", "That", "His", "Her", "Our", "Your", "Their", "And", "For", "With", "New"].contains(m[1]!), let n = roman(m[2]!) else { return m[0]! }
            return "\(m[1]!) \(words(n))"
        }
    }

    // MARK: Model, room and flight numbers

    /// 5070 → "fifty seventy", 101 → "one oh one", 249 → "two forty-nine": how people say labels, not amounts.
    static func pairWords(_ n: Int) -> String {
        func two(_ v: Int) -> String { v < 10 ? "oh " + words(v) : words(v) }
        switch n {
        case 1000...9999:
            if n % 1000 == 0 { return words(n) }
            return n % 100 == 0 ? words(n / 100) + " hundred" : words(n / 100) + " " + two(n % 100)
        case 100...999: return n % 100 == 0 ? words(n) : words(n / 100) + " " + two(n % 100)
        default: return words(n)
        }
    }

    static func replaceLabels(_ text: String) -> String {
        guard text.contains(where: \.isNumber) else { return text }
        // Screens: "1080p", "4K at 60fps".
        var s = replace(text, #"(?<![\w.,])(\d{3,4})([pi])\b(?!\.)"#) { m in
            guard let n = Int(m[1]!), [240, 360, 480, 540, 576, 720, 900, 1080, 1440, 2160, 4320].contains(n) else { return m[0]! }
            return pairWords(n) + " " + m[2]!.uppercased()
        }
        s = replace(s, #"\b(\d{3,4})\s?[x×]\s?(\d{3,4})\b(?!\s*=)"#) { m in "\(pairWords(Int(m[1]!) ?? 0)) by \(pairWords(Int(m[2]!) ?? 0))" } // 1920x1080
        s = replace(s, #"\b401\s?\(?[kK]\b\)?"#) { _ in "four oh one K" }
        s = replace(s, #"\b2FA\b"#) { _ in "two F.A" }
        s = replace(s, #"(?<=\b(?:a|the|first|next|my|your|charity) )(5|10)[Kk]\b(?! [a-z]+s\b)"#) { m in (m[1] == "5" ? "five" : "ten") + " K" } // a 5K run
        s = replace(s, #"(?<![\w.,-])(20|50)-\1(?![\w.,-]\d)"#) { m in words(Int(m[1]!) ?? 0) + "-" + words(Int(m[1]!) ?? 0) } // 50-50
        // Graphics cards and processors: "RTX 5070 Ti", "Ryzen 7 7800X3D".
        s = replace(s, #"\b((?:RTX|GTX|RX|GT|MX|Radeon|GeForce|Ryzen(?: \d)?|Core i\d|Xeon|EPYC|Threadripper)[ -]?)(\d{3,5})(?:\s?(Ti|TI)\b)?(?=(\w)?)"#) { m in
            guard let n = Int(m[2]!) else { return m[0]! }
            let number = n < 10_000 ? pairWords(n) : words(n / 1000) + " " + pairWords(n % 1000)
            return m[1]!.replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces) + " " + number + (m[3] == nil ? "" : " T.I") + (m[4] == nil ? "" : " ")
        }
        // "Room 101", "Flight 249", "BA 249", "error 404", "Route 66", "Highway 101".
        s = replace(s, #"\b((?:[Rr]oom|[Ss]uite|[Aa]partment|[Ff]light(?: [A-Z][A-Z0-9])?|[Rr]oute|[Ii]nterstate|[Hh]ighway|[Bb]us|[Tt]rain|[Gg]ate|[Ee]rror(?: code)?|[Hh]all|[Ll]ocker|[Cc]hannel|Boeing|Airbus A)\s?)(\d{3,4})\b(?![.,]\d|\s?(?:people|percent|%|degrees|miles|meters))"#) { m in
            m[1]!.trimmingCharacters(in: .whitespaces) + " " + pairWords(Int(m[2]!) ?? 0)
        }
        s = replace(s, #"(?<=\b[Ff]light )([A-Z][A-Z0-9])(?= [a-z])"#) { m in spelled(m[1]!) }
        s = replace(s, #"\bv\.?\s?(?=\d+(?:\.\d+)*\b)"#) { _ in "version " } // v2.0
        return s
    }

    // MARK: Chat shorthand and maths

    private static let shorthand: [String: String] = [
        "idk": "I don't know", "btw": "by the way", "imo": "in my opinion", "imho": "in my humble opinion", "tbh": "to be honest",
        "omg": "oh my god", "brb": "be right back", "ttyl": "talk to you later", "ikr": "I know, right", "nvm": "never mind",
        "rn": "right now", "smh": "shaking my head", "thx": "thanks", "pls": "please", "plz": "please", "ppl": "people",
        "bc": "because", "b/c": "because", "w/o": "without", "w/out": "without", "w/": "with", "tl;dr": "too long, didn't read", "tldr": "too long, didn't read",
        "aka": "also known as", "a.k.a.": "also known as", "jk": "just kidding", "irl": "in real life", "ily": "I love you",
        "dont": "don't", "cant": "can't", "wont": "won't", "didnt": "didn't", "doesnt": "doesn't", "isnt": "isn't", "wasnt": "wasn't",
        "couldnt": "couldn't", "wouldnt": "wouldn't", "shouldnt": "shouldn't", "youre": "you're", "theyre": "they're", "thats": "that's",
        "whats": "what's", "ive": "I've", "im": "I'm",
    ]

    static func replaceShorthand(_ text: String) -> String {
        var s = text
        if s.contains("<3") {
            // "I <3 you" is a heart; "x <3" and "scores <3 points" are maths. A heart after the words is like an emoji: not said.
            s = replace(s, #"(?<=\b(?:I|we|We|you|You|they|They) )<3+(?= (?!(?:points?|percent|times|of)\b)[A-Za-z])"#) { _ in "love" }
            s = replace(s, #"(?:^|(?<=[.,!?)\n])|(?<=\b(?:you|u|ya|it|this|love|thanks|thx|thank|all|guys|much|everyone|him|her|them|us|night|day|morning)))[ ]?<3+(?=\s*(?:$|[\n.,!?)]))"#, options: [.caseInsensitive]) { _ in "" }
        }
        s = replace(s, #"(?<![\w./@#-])(idk|btw|imho|imo|tbh|omg|brb|ttyl|ikr|nvm|rn|smh|thx|pls|plz|ppl|bc|b/c|w/out|w/o|w/(?=\s|\w)|tl;dr|tldr|aka|a\.k\.a\.|jk|irl|ily|dont|cant|wont|didnt|doesnt|isnt|wasnt|couldnt|wouldnt|shouldnt|youre|theyre|thats|whats|ive|im)(?![\w@/-]|\.\w)"#,
                        options: [.caseInsensitive]) { m in
            let word = m[0]!
            // "IM" and "RN" in capitals are initials; "BTW" and "TL;DR" are still shorthand.
            if word == word.uppercased(), ["RN", "BC", "IM", "PLS", "JK", "IVE", "IRL", "PPL", "IMO", "BRB"].contains(word) { return word }
            let long = shorthand[word.lowercased()] ?? word
            return word.first!.isUppercase ? long.prefix(1).uppercased() + long.dropFirst() : long
        }
        s = replace(s, #"\bYoY\b"#) { _ in "year over year" }
        // "$4.99/mo", "60 miles/hour", "twice/week".
        s = replace(s, #"(?<=[\w%])\s?/\s?(month|mo|year|yr|week|wk|day|hour|hr|minute|person|user|night|seat|unit|gallon|liter)\b(?!/)"#) { m in
            " per " + (["mo": "month", "yr": "year", "wk": "week", "hr": "hour"][m[1]!] ?? m[1]!)
        }
        s = replace(s, #"\bw/(?=\w)"#) { _ in "with " }
        s = replace(s, #"\bAKA\b"#) { _ in "also known as" }
        s = replace(s, #"\bQ\s?&\s?A\b"#) { _ in "Q and A" }
        s = replace(s, #"\bR\s?&\s?D\b"#) { _ in "R and D" }
        s = replace(s, #"\b([CF])#(?!\w)"#) { m in m[1]! + " sharp" }
        return replace(s, #"(?<![\w.])\.NET\b"#) { _ in "dot net" }
    }

    static func replaceMath(_ text: String) -> String {
        var s = text
        // Raised and lowered figures: m², x³, CO₂.
        if s.contains(where: { "²³₀₁₂₃₄₅₆₇₈₉".contains($0) }) {
            s = replace(s, #"(?<=\d)\s?(km|cm|mm|m|ft|mi|in)([²³])"#) { m in
                let names = ["km": "kilometers", "cm": "centimeters", "mm": "millimeters", "m": "meters", "ft": "feet", "mi": "miles", "in": "inches"]
                return (m[2] == "²" ? " square " : " cubic ") + names[m[1]!]!
            }
            s = s.replacingOccurrences(of: "²", with: " squared").replacingOccurrences(of: "³", with: " cubed")
            s = replace(s, #"\bmc(?= squared)"#) { _ in "M C" }
            for (i, c) in "₀₁₂₃₄₅₆₇₈₉".enumerated() { s = s.replacingOccurrences(of: String(c), with: String(i)) }
        }
        s = replace(s, #"\bCO2\b"#) { _ in "C.O two" }
        s = replace(s, #"(?<=[\w)])\^\(?(-?\w+)\)?"#) { m in
            m[1] == "2" ? " squared" : m[1] == "3" ? " cubed" : " to the power of " + (m[1]!.hasPrefix("-") ? "minus " + m[1]!.dropFirst() : m[1]!)
        }
        // "10 - 3 = 7", "5 * 3", "6 / 2 = 3": only sums, so ranges and dashes in sentences stay.
        s = replace(s, #"(?<=\d)\s+-\s+(?=\d+(?:\.\d+)?\s*(?:[=+*/×÷-]|$))"#) { _ in " minus " }
        s = replace(s, #"(?<=\d)\s?[x×]\s?(?=\d+(?:\.\d+)?\s*=)"#) { _ in " times " }
        s = replace(s, #"(?<=\d)\s*\*\s*(?=\d)"#) { _ in " times " }
        s = replace(s, #"(?<=\d)\s+/\s+(?=\d)"#) { _ in " divided by " }
        s = replace(s, #"(?<=[\w)%])\s*(<=|>=|≤|≥|≠|!=|≈|±|<|>)\s*(?=[$£€]?\d|[a-z]\b)"#) { m in
            let names = ["<=": "is at most", "≤": "is at most", ">=": "is at least", "≥": "is at least", "≠": "is not", "!=": "is not",
                         "≈": "is about", "±": "plus or minus", "<": "is less than", ">": "is greater than"]
            return " \(names[m[1]!]!) "
        }
        s = replace(s, #"(?<=[\w.)]) / (?=[\w(])"#) { _ in ", " } // "8 p.m. / 11 p.m."
        s = replace(s, #"√\s?"#) { _ in "the square root of " }
        s = s.replacingOccurrences(of: "π", with: "pi")
        s = replace(s, #"\s*(?:→|⇒|➜|=>|->)\s*"#) { _ in ", " }
        s = replace(s, #"[™®©]"#) { _ in "" }
        return s
    }
}
