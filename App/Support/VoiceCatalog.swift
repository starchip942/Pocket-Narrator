import Foundation
import TTSCore

/// Every voice each model supports, known before the model is loaded, so pickers and samples work right away.
/// The app reads English text; voices recorded in other languages speak it with their own accent.
enum VoiceCatalog {
    static func voices(for model: ModelID) -> [VoiceOption] {
        switch model {
        case .kokoro: return kokoro
        case .zonos3Mini: return zonos
        case .caramel2: return caramel
        case .phonon: return phonon
        case .voxcpm2: return voxcpm2
        }
    }

    /// A saved voice ID as it is today: Caramel 2's old tones ("male-happy") are now its plain voices.
    static func current(_ id: String, for model: ModelID) -> String {
        model == .caramel2 ? CaramelVoice.speaker(id).rawValue : id
    }

    /// Voices grouped for display: English first, then other accents alphabetically.
    static func groups(for model: ModelID) -> [(name: String, voices: [VoiceOption])] {
        let all = voices(for: model)
        var order: [String] = []
        for v in all where !order.contains(v.group) { order.append(v.group) }
        let sorted = order.sorted { a, b in
            if a.hasPrefix("English") != b.hasPrefix("English") { return a.hasPrefix("English") }
            return a < b
        }
        return sorted.map { g in (g, all.filter { $0.group == g }) }
    }

    static func defaultVoice(for model: ModelID) -> String {
        switch model {
        case .kokoro: return "am_adam"
        case .zonos3Mini: return "savannah"
        case .caramel2: return CaramelVoice.Speaker.female.rawValue
        case .phonon: return "hadley"
        case .voxcpm2: return "arthur"
        }
    }

    // MARK: Caramel 2 (TTSCore/CaramelText.swift)

    static let caramel = [
        VoiceOption(id: CaramelVoice.Speaker.female.rawValue, name: "Female", detail: "Natural", group: "English"),
        VoiceOption(id: CaramelVoice.Speaker.male.rawValue, name: "Male", detail: "Natural", group: "English"),
    ]

    // MARK: Phonon: 41 of the 42 English voices in gradium/phonon-voices
    // PhononEngine finds a voice's file by its name, so the names have to stay as they are.

    static let phonon: [VoiceOption] = [
        ("zoey", "Zoey", "Female, playful", "English, American"),
        ("juniper", "Juniper", "Female, cheerful", "English, American"),
        ("everly", "Everly", "Female, soft and relaxed", "English, American"),
        ("harper", "Harper", "Female, confident and friendly", "English, American"),
        ("hadley", "Hadley", "Female, calm and kind", "English, American"),
        ("delia", "Delia", "Female, low and grounded", "English, American"),
        ("marlowe", "Marlowe", "Female, bubbly", "English, American"),
        ("brooklyn", "Brooklyn", "Female, warm and lively", "English, American"),
        ("easton", "Easton", "Male, punchy", "English, American"),
        ("micah", "Micah", "Male, playful", "English, American"),
        ("trevor", "Trevor", "Male, resonant", "English, American"),
        ("russell", "Russell", "Male, high energy", "English, American"),
        ("preston", "Preston", "Male, steady and clear", "English, American"),
        ("miles", "Miles", "Male, resonant", "English, American"),
        ("sterling", "Sterling", "Male, theatrical", "English, American"),
        ("maeve", "Maeve", "Female, bright", "English, British"),
        ("freya", "Freya", "Female, young and quick", "English, British"),
        ("pippa", "Pippa", "Female, upbeat", "English, British"),
        ("elodie-rose", "Elodie-Rose", "Female, young and crisp", "English, British"),
        ("imogen", "Imogen", "Female, friendly", "English, British"),
        ("lottie", "Lottie", "Female, lively", "English, British"),
        ("bryony", "Bryony", "Female, rich and relaxed", "English, British"),
        ("tilly", "Tilly", "Female, welcoming", "English, British"),
        ("alfie", "Alfie", "Male, punchy", "English, British"),
        ("hugh", "Hugh", "Male, soft and close", "English, British"),
        ("edwin", "Edwin", "Male, firm and tidy", "English, British"),
        ("spencer", "Spencer", "Male, light and patient", "English, British"),
        ("toby", "Toby", "Male, attentive", "English, British"),
        ("teddy", "Teddy", "Male, quick", "English, British"),
        ("reuben", "Reuben", "Male, confident", "English, British"),
        ("captain-silas-blackwater", "Captain Silas Blackwater", "Male, pirate captain", "English, character"),
        ("old-mortlake", "Old Mortlake", "Male, gravedigger", "English, character"),
        ("azgorath", "Azgorath", "Demon, very deep", "English, character"),
        ("fennick-the-young-elf", "Fennick the Young Elf", "Elf boy, curious", "English, character"),
        ("the-thing-under-the-stairs", "The Thing Under the Stairs", "Monster, growling", "English, character"),
        ("vyrmathrax-the-ancient", "Vyrmathrax the Ancient", "Dragon, deep and slow", "English, character"),
        ("grub-the-ogre", "Grub the Ogre", "Ogre, gruff and friendly", "English, character"),
        ("master-aldric", "Master Aldric", "Male, old wizard", "English, character"),
        ("the-snow-queen", "The Snow Queen", "Female, cool and regal", "English, character"),
        ("sir-bramwell", "Sir Bramwell", "Male, pompous knight", "English, character"),
        ("fairy-godmother", "Fairy Godmother", "Female, warm and gentle", "English, character"),
    ].map { VoiceOption(id: $0.0, name: $0.1, detail: $0.2, group: $0.3) }

    // MARK: VoxCPM2

    /// VoxCPM2 has no built-in speakers. Each of these was designed once from a short description with the full
    /// model, and the app clones it from a bundled reference clip (Resources/VoiceRefs/voxcpm2_<id>.m4a) that
    /// says `voxcpm2ReferenceText`, so a voice sounds the same in every part of every reading.
    static let voxcpm2 = [
        VoiceOption(id: "nora", name: "Nora", detail: "Female, calm narrator", group: "English"),
        VoiceOption(id: "clara", name: "Clara", detail: "Female, warm and gentle", group: "English"),
        VoiceOption(id: "maya", name: "Maya", detail: "Female, bright and friendly", group: "English"),
        VoiceOption(id: "evelyn", name: "Evelyn", detail: "Female, older and soft", group: "English"),
        VoiceOption(id: "arthur", name: "Arthur", detail: "Male, deep narrator", group: "English"),
        VoiceOption(id: "daniel", name: "Daniel", detail: "Male, clear and friendly", group: "English"),
        VoiceOption(id: "leo", name: "Leo", detail: "Male, relaxed", group: "English"),
        VoiceOption(id: "walter", name: "Walter", detail: "Male, older and warm", group: "English"),
    ]

    /// What every VoxCPM2 reference clip says.
    static let voxcpm2ReferenceText = "The morning light came slowly over the hills, and the town began to wake. A cup of tea, an open window, and a long day ahead."

    static func voxcpm2ReferenceURL(voice: String) -> URL? {
        resourceURL(name: "voxcpm2_\(voice)", subdirectory: "VoiceRefs")
    }

    /// Bundled sample clip for a voice, if there is one (Resources/Samples/<model>_<voice>.m4a).
    /// Looks in the app itself, then in any resource bundle inside it (where Swift Playgrounds builds put them).
    static func sampleURL(model: ModelID, voice: String) -> URL? {
        resourceURL(name: "\(model.rawValue)_\(voice)", subdirectory: "Samples")
    }

    private static func resourceURL(name: String, subdirectory: String) -> URL? {
        for bundle in resourceBundles {
            if let url = bundle.url(forResource: name, withExtension: "m4a", subdirectory: subdirectory)
                ?? bundle.url(forResource: name, withExtension: "m4a") {
                return url
            }
        }
        return nil
    }

    private static let resourceBundles: [Bundle] = {
        var bundles = [Bundle.main]
        if let base = Bundle.main.resourceURL,
           let items = try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) {
            bundles += items.filter { $0.pathExtension == "bundle" }.compactMap(Bundle.init(url:))
        }
        return bundles
    }()

    // MARK: Kokoro: all 54 voices in the bundled model

    private static let kokoroLanguages: [Character: String] = [
        "a": "English, American", "b": "English, British", "e": "Spanish", "f": "French", "h": "Hindi",
        "i": "Italian", "j": "Japanese", "p": "Portuguese", "z": "Mandarin",
    ]

    private static let kokoroIDs = [
        "af_heart", "af_alloy", "af_aoede", "af_bella", "af_jessica", "af_kore", "af_nicole", "af_nova", "af_river",
        "af_sarah", "af_sky", "am_adam", "am_echo", "am_eric", "am_fenrir", "am_liam", "am_michael", "am_onyx",
        "am_puck", "am_santa", "bf_alice", "bf_emma", "bf_isabella", "bf_lily", "bm_daniel", "bm_fable",
        "bm_george", "bm_lewis", "ef_dora", "em_alex", "em_santa", "ff_siwis", "hf_alpha", "hf_beta", "hm_omega",
        "hm_psi", "if_sara", "im_nicola", "jf_alpha", "jf_gongitsune", "jf_nezumi", "jf_tebukuro", "jm_kumo",
        "pf_dora", "pm_alex", "pm_santa", "zf_xiaobei", "zf_xiaoni", "zf_xiaoxiao", "zf_xiaoyi", "zm_yunjian",
        "zm_yunxi", "zm_yunxia", "zm_yunyang",
    ]

    static let kokoro: [VoiceOption] = kokoroIDs.map { id in
        let code = Array(id.prefix(2))
        let name = id.dropFirst(3).split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        let gender = code[1] == "f" ? "Female" : "Male"
        return VoiceOption(id: id, name: name, detail: gender, group: kokoroLanguages[code[0]] ?? "Other")
    }

    // MARK: ZONOS3-Mini: 25 of the 27 built-in voices (voices.json)
    // Minjun and Haoran are left out: they don't read English reliably (tested at FP16 and 8-bit, several seeds).

    static let zonos: [VoiceOption] = [
        ("savannah", "Savannah", "Female", "English, American"),
        ("wyatt", "Wyatt", "Male", "English, American"),
        ("imogen", "Imogen", "Female", "English, British"),
        ("rupert", "Rupert", "Male", "English, British"),
        ("cillian", "Cillian", "Male", "English, Irish"),
        ("jett", "Jett", "Male, energetic", "English, character"),
        ("thaddeus", "Thaddeus", "Male, announcer", "English, character"),
        ("willow", "Willow", "Female, soft", "English, character"),
        ("morgana", "Morgana", "Female, witch", "English, character"),
        ("sakura", "Sakura", "Female, anime", "English, character"),
        ("gaspard", "Gaspard", "Male", "French"),
        ("liesel", "Liesel", "Female", "German"),
        ("wolfgang", "Wolfgang", "Male", "German"),
        ("ananya", "Ananya", "Female", "Hindi"),
        ("arjun", "Arjun", "Male", "Hindi"),
        ("ginevra", "Ginevra", "Female", "Italian"),
        ("lorenzo", "Lorenzo", "Male", "Italian"),
        ("seoyeon", "Seoyeon", "Female", "Korean"),
        ("meilin", "Meilin", "Female", "Mandarin"),
        ("leonor", "Leonor", "Female", "Portuguese"),
        ("thiago", "Thiago", "Male", "Portuguese"),
        ("ximena", "Ximena", "Female", "Spanish"),
        ("rodrigo", "Rodrigo", "Male", "Spanish"),
        ("sravya", "Sravya", "Female", "Telugu"),
        ("chaitanya", "Chaitanya", "Male", "Telugu"),
    ].map { VoiceOption(id: $0.0, name: $0.1, detail: $0.2, group: $0.3) }
}
