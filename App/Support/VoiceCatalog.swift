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
        case .voxcpm2: return voxcpm2
        }
    }

    /// Different speakers: Caramel 2's tones are one voice speaking in different ways.
    static func speakerCount(for model: ModelID) -> Int {
        model == .caramel2 ? CaramelVoice.Speaker.allCases.count : voices(for: model).count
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
        case .caramel2: return CaramelVoice.id(.female, .normal)
        case .voxcpm2: return "arthur"
        }
    }

    // MARK: Caramel 2: two speakers, each in six tones (TTSCore/CaramelText.swift)

    static let caramel: [VoiceOption] = CaramelVoice.Speaker.allCases.flatMap { speaker in
        CaramelVoice.Tone.allCases.map { tone in
            let name = speaker == .female ? "Female" : "Male"
            let detail: String
            switch tone {
            case .normal: detail = "Natural"
            case .happy: detail = "Happy"
            case .excited: detail = "Excited"
            case .thinking: detail = "Thoughtful"
            case .serious: detail = "Serious"
            case .shout: detail = "Shouting"
            }
            return VoiceOption(id: CaramelVoice.id(speaker, tone), name: tone == .normal ? name : "\(name), \(detail)",
                               detail: detail, group: name)
        }
    }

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
