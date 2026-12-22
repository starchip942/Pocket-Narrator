import Foundation

/// Words spelled the same but said two ways ("I read it yesterday", "live music", "a lead pipe"). The word classes from
/// the system tagger don't settle these, because it doesn't give tenses, so the words around them decide.
extension MisakiG2P {
    private static let modals: Set<String> = ["to", "will", "would", "can", "could", "should", "must", "may", "might", "shall", "do", "does", "did",
                                              "didn't", "don't", "doesn't", "can't", "won't", "couldn't", "wouldn't", "shouldn't", "cannot",
                                              "please", "let's", "i'll", "you'll", "we'll", "they'll", "he'll", "she'll", "it'll", "i'd", "you'd", "we'd", "they'd"]
    private static let determiners: Set<String> = ["a", "an", "the", "this", "that", "my", "your", "his", "her", "its", "our", "their", "no", "any",
                                                   "every", "each", "some", "these", "those", "another"]
    private static let subjects: Set<String> = ["i", "you", "we", "they", "he", "she", "it", "who"]
    private static let have: Set<String> = ["have", "has", "had", "haven't", "hasn't", "hadn't", "having", "i've", "you've", "we've", "they've", "who've",
                                            "was", "were", "been", "being", "is", "are", "be", "isn't", "wasn't", "weren't", "aren't", "well", "widely"]
    private static let between: Set<String> = ["already", "just", "ever", "never", "not", "you", "i", "he", "she", "we", "they", "also", "only", "since",
                                               "recently", "often", "always", "all", "once", "both", "been", "being"]
    private static let past: Set<String> = ["yesterday", "ago", "last", "earlier", "previously", "once", "before", "then", "was", "were", "had", "did",
                                            "said", "told", "went", "sat", "took", "when", "liked", "loved", "found", "thought", "got"]

    /// The word class with the certain cases put right: a thing after "the", an action after "to" or "will".
    func refined(_ tag: String?, at index: Int, in tokens: [Token]) -> String? {
        guard index > 0, !tokens[index - 1].isPunctuation else { return tag }
        let before = Self.plain(tokens[index - 1])
        let verb = tag?.hasPrefix("VB") == true, noun = tag?.hasPrefix("NN") == true
        if Self.determiners.contains(before), before != "that", verb || (tag == nil && before != "that") {
            // "the live show", "the close friend" aren't things themselves.
            return ["live", "close"].contains(Self.plain(tokens[index])) ? "JJ" : (tag == nil ? nounIfNeeded(tokens[index].text) : "NN")
        }
        if Self.modals.contains(before) || ["i", "we", "they"].contains(before), before != "to", noun || tag == nil { return verbIfNeeded(tokens[index].text) ?? tag }
        if before == "to", tag == nil { return verbIfNeeded(tokens[index].text) }
        return tag
    }

    private func nounIfNeeded(_ word: String) -> String? { hasReading(word, "NOUN") ? "NN" : nil }
    private func verbIfNeeded(_ word: String) -> String? { hasReading(word, "VERB") ? "VB" : nil }

    static func plain(_ token: Token) -> String { token.text.replacingOccurrences(of: "’", with: "'").lowercased() }

    func homograph(at index: Int, in tokens: [Token]) -> String? {
        let word = Self.plain(tokens[index])
        guard Self.watched.contains(word) else { return nil }
        // The words around it in the same clause; "" past a punctuation mark or the edge of the text.
        func near(_ offset: Int) -> String {
            var i = index
            for _ in 0..<abs(offset) {
                i += offset > 0 ? 1 : -1
                guard tokens.indices.contains(i), !tokens[i].isPunctuation else { return "" }
            }
            return Self.plain(tokens[i])
        }
        let p1 = near(-1), p2 = near(-2), n1 = near(1), n2 = near(2)
        let raw = tokens[index].text
        // "let me read", "it helps them read", "please carefully read", "can easily read": the plain verb.
        let helped = ["me", "him", "her", "them", "us", "people", "kids", "children"].contains(p1)
            && ["let", "lets", "letting", "help", "helps", "helped", "helping", "make", "makes", "made", "watch", "hear", "heard"].contains(p2)
        let plainVerb = helped || (p1.hasSuffix("ly") && Self.modals.contains(p2))
        switch word {
        case "a":
            // "Q and A", "vitamin A", "plan A": the letter.
            guard raw == "A", index > 0 else { return nil }
            let letter = ["vitamin", "plan", "grade", "hepatitis", "option", "group", "team", "section", "type", "appendix", "block", "exhibit", "side", "class", "an", "the", "straight"].contains(p1)
            return n1.isEmpty || letter || (p1 == "and" && p2 == "q") ? "ˈA" : nil
        case "it", "us":
            // "the IT team", "the US": initials, unless the sentence is shouting.
            guard raw == raw.uppercased() else { return nil }
            let shouting = [index - 1, index + 1].contains { i in
                tokens.indices.contains(i) && tokens[i].text.count > 1 && isShouting(tokens[i].text)
            }
            if shouting { return nil }
            if word == "us" { return nnp("US") }
            let it = ["the", "an", "our", "your", "their", "in", "and", "of", "for", "with", "my", "company's"].contains(p1)
                || ["department", "support", "team", "manager", "staff", "specialist", "professional", "professionals", "industry", "infrastructure",
                    "security", "guy", "consultant", "sector", "services", "company", "systems", "job", "jobs", "worker", "workers", "admin", "project", "projects"].contains(n1)
            return it ? nnp("IT") : nil
        case "am":
            return raw == "AM" && p1 != "i" ? nnp("AM") : nil
        case "id", "ids", "ad", "est", "hr", "pr", "la", "ma", "pa", "ba", "ms", "er", "ar", "mit", "ups", "os", "ai":
            // Initials that are also words. In capitals next to normal writing they're initials.
            guard raw == "IDs" || (raw == raw.uppercased() && raw != "IDS") else { return nil }
            return raw == "IDs" ? nnp("ID").map { $0 + "z" } : nnp(raw)
        case "who":
            return raw == "WHO" && p1 == "the" ? nnp("WHO") : nil
        case "read":
            if plainVerb || (p1.hasSuffix("ly") && p2.isEmpty) { return "ɹˈid" }
            if Self.modals.contains(p1) || ["and", "a", "good", "quick", "great", "long", "easy", "must"].contains(p1) && !Self.have.contains(p2) {
                // "sat down and read it" is past; "come and read it" isn't.
                return p1 == "and" && hasPast(before: index, in: tokens) ? "ɹˈɛd" : "ɹˈid"
            }
            for back in 1...4 {
                let w = near(-back)
                if Self.have.contains(w) { return "ɹˈɛd" }
                if !Self.between.contains(w) { break }
            }
            if ["he", "she", "it", "who", "everyone", "someone", "nobody", "everybody"].contains(p1) { return "ɹˈɛd" }
            if ["never", "just", "once", "also", "quickly", "finally"].contains(p1), Self.subjects.contains(p2) { return hasPast(anywhere: index, in: tokens) || p1 != "also" ? "ɹˈɛd" : nil }
            if ["i", "you", "we", "they"].contains(p1) { return hasPast(anywhere: index, in: tokens) ? "ɹˈɛd" : "ɹˈid" }
            // "The sign read", "Dad read the letter".
            if !p1.isEmpty, !p1.hasSuffix("s"), !["also", "then", "or", "not", "but", "always", "often", "people", "children", "first", "now"].contains(p1) { return "ɹˈɛd" }
            return "ɹˈid"
        case "live":
            if ["go", "goes", "going", "went", "gone", "is", "are", "was", "were", "be", "it's", "we're", "i'm", "a", "the", "an", "broadcast", "streamed", "streaming", "watch",
                "perform", "performed", "performing", "recorded", "now", "this", "their", "his", "her", "our", "your", "my"].contains(p1) { return "lˈIv" }
            if Self.modals.contains(p1) || Self.subjects.contains(p1) || ["people", "still", "who", "families", "and", "not", "never", "always", "where", "long"].contains(p1) { return "lˈɪv" }
            if ["music", "show", "shows", "stream", "streams", "streaming", "event", "events", "broadcast", "broadcasts", "concert", "concerts", "audience", "tv", "television",
                "chat", "coverage", "performance", "performances", "updates", "update", "sports", "recording", "album", "version", "demo", "session", "sessions", "action", "data",
                "view", "wallpaper", "photo", "photos", "activities", "video", "videos", "from", "bands", "band"].contains(n1) { return "lˈIv" }
            return ["in", "on", "with", "at", "for", "together", "alone", "there", "here", "near", "forever", "longer", "through", "by", "under", "among", "your", "up", "life"].contains(n1) ? "lˈɪv" : nil
        case "lives":
            if ["our", "their", "your", "his", "her", "my", "the", "of", "save", "saved", "saves", "saving", "many", "those", "these", "people's", "nine", "daily", "private", "changed", "change", "changing", "both", "all", "two", "three", "past", "whose", "million", "lost"].contains(p1) { return "lˈIvz" }
            if ["he", "she", "it", "who", "that", "still", "now", "one", "also", "and", "nobody", "everyone", "someone"].contains(p1)
                || ["in", "on", "with", "at", "near", "alone", "here", "there", "next", "down", "by", "up", "under"].contains(n1) { return "lˈɪvz" }
            return nil
        case "close":
            if n1 == "to" { return "klˈOs" }
            if plainVerb { return "klˈOz" }
            if Self.modals.contains(p1) || Self.subjects.contains(p1) || ["not", "never", "and", "then", "shops", "stores", "banks", "eyes", "doors", "markets"].contains(p1) && n1 != "to" { return "klˈOz" }
            if p1.isEmpty, ["the", "your", "this", "that", "all", "it", "any", "my", "both", "a", "an"].contains(n1) { return "klˈOz" }
            return p1.isEmpty ? nil : "klˈOs"
        case "lead":
            let metal = ["pipe", "pipes", "paint", "paints", "poisoning", "pencil", "pencils", "acid", "battery", "batteries", "bullet", "bullets", "shot", "exposure", "contamination", "weights", "levels", "dust"].contains(n1)
                || (p1 == "of" && ["made", "traces", "levels", "amount", "amounts", "ounces", "pounds", "tons", "kilograms", "full", "out", "instead", "free"].contains(p2))
                || (["contains", "contain", "containing", "toxic", "molten"].contains(p1))
            return metal ? "lˈɛd" : nil
        case "wind", "winds":
            let verb = (["up", "down", "around", "through", "back", "along", "its"].contains(n1) || (Self.modals.contains(p1) && ["the", "it", "my", "your"].contains(n1)))
                && (p1.isEmpty || Self.modals.contains(p1) || Self.subjects.contains(p1) || ["and", "road", "river", "path", "trail", "that", "which", "stairs"].contains(p1))
                || (p1.isEmpty && n1 == "it")
            return verb ? (word == "wind" ? "wˈInd" : "wˈIndz") : (word == "wind" ? "wˈɪnd" : "wˈɪndz")
        case "tear":
            let crying = ["eye", "eyes", "cheek", "cheeks", "face", "gas", "drop", "drops", "duct", "ducts"]
            if (1...5).contains(where: { crying.contains(near($0)) }) || ["shed", "single"].contains(p1) { return "tˈɪɹ" }
            if Self.modals.contains(p1) || Self.subjects.contains(p1) || p2 == "wear" || ["in", "up", "down", "apart", "off", "it", "them", "the", "this", "open", "out", "into", "through", "away", "along"].contains(n1) { return "tˈɛɹ" }
            return nil
        case "tears":
            if ["he", "she", "it", "that", "which"].contains(p1) || ["up", "apart", "off", "through", "into"].contains(n1) { return "tˈɛɹz" }
            return "tˈɪɹz"
        case "bass":
            let fish = ["fish", "fishing", "boat"].contains(n1) || ["sea", "largemouth", "smallmouth", "striped", "caught", "catch", "fried", "grilled", "fresh"].contains(p1) || (p1 == "a" && ["caught", "catch"].contains(p2))
            return fish ? "bˈæs" : "bˈAs"
        case "bow":
            return n1 == "down" || n1 == "to" || n1 == "before" || n1 == "out" || p1 == "to" || p2 == "take" || p2 == "took" || p2 == "polite" || ["polite", "deep", "ship's"].contains(p1) ? "bˈW" : "bˈO"
        case "dove":
            return ["into", "in", "under", "down", "off", "deep", "right", "straight", "headfirst", "for"].contains(n1) && (Self.subjects.contains(p1) || ["then", "and"].contains(p1)) ? "dˈOv" : "dˈʌv"
        case "minute":
            return ["detail", "details", "amount", "amounts", "quantities", "particles", "differences", "changes", "traces"].contains(n1) ? "mInˈut" : "mˈɪnət"
        case "wound":
            return ["up", "down", "around", "tight", "tightly", "through"].contains(n1) ? "wˈWnd" : "wˈund"
        case "use":
            if ["the", "a", "of", "no", "in", "this", "its", "their", "everyday", "daily", "personal", "home", "commercial", "fair", "drug", "water", "energy", "any", "for", "makes", "make", "made", "good", "own", "regular", "heavy"].contains(p1),
               !["the", "a", "an", "your", "it", "them", "this", "these"].contains(n1) { return "jˈus" }
            return Self.modals.contains(p1) || Self.subjects.contains(p1) ? "jˈuz" : nil
        case "uses":
            return ["he", "she", "it", "that", "which", "who", "also", "app", "one"].contains(p1) || ["a", "an", "the", "your", "its", "only", "less", "more"].contains(n1) ? "jˈuzᵻz" : nil
        case "used":
            // "it's used to make bread" (the verb) against "I'm used to it", "she used to sing".
            guard n1 == "to" else { return nil }
            let be: Set<String> = ["is", "are", "was", "were", "be", "been", "being", "it's", "they're", "that's", "commonly", "often", "widely", "mostly", "usually", "typically", "generally", "mainly", "also", "sometimes"]
            guard be.contains(p1) else { return "jˈust" }
            return n2.hasSuffix("ing") || ["it", "the", "this", "that", "him", "her", "them", "a", "my", "your", "his", "our", "their", "being", ""].contains(n2) ? "jˈust" : "jˈuzd"
        case "content":
            // The adjective only after "is", "feel" and the like; otherwise it's what a page or video holds.
            return ["is", "are", "was", "were", "be", "been", "feel", "feels", "felt", "am", "i'm", "he's", "she's", "very", "quite", "perfectly", "seem", "seemed", "not"].contains(p1) ? "kəntˈɛnt" : "kˈɑntɛnt"
        case "resume", "resumes":
            guard ["a", "my", "your", "his", "her", "the", "their", "this", "updated", "of", "and", "strong", "good"].contains(p1) || ["template", "writing", "builder", "tips", "format"].contains(n1) else { return nil }
            return word == "resume" ? "ɹˈɛzəmˌA" : "ɹˈɛzəmˌAz"
        default:
            return nil
        }
    }

    private static let watched: Set<String> = ["am", "id", "ids", "ad", "est", "hr", "pr", "la", "ma", "pa", "ba", "ms", "er", "ar", "mit", "ups", "os", "ai", "a", "it", "us", "who", "read", "live", "lives", "close", "lead", "wind", "winds", "tear", "tears", "bass", "bow",
                                               "dove", "minute", "wound", "use", "uses", "used", "content", "resume", "resumes"]

    /// A sign of the past in the same sentence ("yesterday", "was").
    private func hasPast(anywhere index: Int, in tokens: [Token]) -> Bool {
        let stop: (Token) -> Bool = { [".", "!", "?", "…"].contains($0.text) }
        let start = tokens[..<index].lastIndex(where: stop).map { $0 + 1 } ?? 0
        let end = tokens[index...].firstIndex(where: stop) ?? tokens.endIndex
        return tokens[start..<end].contains { Self.past.contains(Self.plain($0)) }
    }

    private func hasPast(before index: Int, in tokens: [Token]) -> Bool {
        let start = tokens[..<index].lastIndex { [".", "!", "?", "…"].contains($0.text) }.map { $0 + 1 } ?? 0
        return tokens[start..<index].contains { Self.past.contains(Self.plain($0)) || (Self.plain($0).hasSuffix("ed") && $0.text.count > 3) }
    }
}
