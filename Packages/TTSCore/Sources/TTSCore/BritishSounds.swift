/// American sounds → British ones, in Kokoro's symbols, for words only known in American: everyday names, the neural
/// guesser's answers and homographs. Changes what differs everywhere: r is silent unless a vowel follows, "hot" has a
/// round o, t stays t, and long vowels are marked. British sounds come out unchanged, apart from rare cases.
enum BritishSounds {
    private static let beforeR: [Character: String] = ["ɜ": "ɜː", "ɑ": "ɑː", "ɔ": "ɔː", "ə": "ə", "ɪ": "ɪə", "ɛ": "ɛː", "ʊ": "ʊə"]

    static func from(_ american: String) -> String {
        let c = Array(american)
        var out = "", i = 0
        while i < c.count {
            let next = i + 1 < c.count ? c[i + 1] : " "
            if next == "ɹ", let long = beforeR[c[i]] {
                let after = c[(i + 2)...].first { $0 != MisakiG2P.primary && $0 != MisakiG2P.secondary }
                if let after, MisakiG2P.vowels.contains(after) || after == "ᵊ" {
                    // "merry", "mirror": the vowel stays short.
                    out += ("ɛɪ".contains(c[i]) ? String(c[i]) : long) + "ɹ"
                } else {
                    out += long
                }
                i += 2
                continue
            }
            switch c[i] {
            case "ɾ", "T", "ʔ": out += "t"
            case "ᵻ": out += "ɪ"
            case "æ": out += "a"
            case "O": out += "Q"
            case "ɑ" where next != "ː": out += "ɒ"
            case "ɔ" where next != "ː", "ɜ" where next != "ː", "u" where next != "ː": out += "\(c[i])ː"
            case "i" where next != "ː":
                // Long when stressed ("see"), short at the end ("happy") and before a vowel ("radio").
                let stressed = i > 0 && (c[i - 1] == MisakiG2P.primary || c[i - 1] == MisakiG2P.secondary)
                out += stressed ? "iː" : MisakiG2P.vowels.contains(next) ? "ɪ" : "i"
            default: out.append(c[i])
            }
            i += 1
        }
        return out
    }
}
