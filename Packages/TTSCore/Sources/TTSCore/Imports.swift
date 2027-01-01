import Foundation

// MARK: - What Pro users can import (docs/IMPORTING.md)
//
// An iPhone can't run "any model": every model family needs code compiled into the app that knows its design,
// and App Review (guideline 2.5.2) forbids downloading code. So imports are limited to families the app already
// has code for. The files themselves are only data (weights, token lists).
//
// - Piper voices (VITS, ONNX): run by sherpa-onnx. A raw Piper voice (.onnx + .onnx.json) is converted on the
//   device: tokens.txt is written from the JSON and the metadata sherpa-onnx needs is appended to the .onnx file.
// - ZONOS3-Mini checkpoints in the Swift-MLX layout (fine-tunes made with the same converter as our own build).
// - Your own voice: a 192-number ZONOS speaker embedding made from a short recording (CustomVoice below).

public enum ImportKind: String, Codable, Sendable, CaseIterable {
    case piper
    case zonos3

    public var displayName: String {
        switch self {
        case .piper: return "Piper voice"
        case .zonos3: return "ZONOS3-Mini model"
        }
    }
}

/// A model the user imported. Stored as `manifest.json` in its own folder.
public struct ImportedModel: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var kind: ImportKind
    /// 0 when unknown until the model loads.
    public var sampleRate: Int
    public var speakers: Int
    public var bytes: Int64
    /// "Files" or "huggingface.co/owner/repo".
    public var source: String
    public var addedAt: Date
    /// Main files inside the model folder, so the engine needn't search.
    public var modelFile: String?
    public var tokensFile: String?
    /// The voice's own lexicon; nil means the shared English one.
    public var lexiconFile: String?
    /// "owner/repo@path/to/model" for Hugging Face imports, so the same voice isn't added twice. nil for Files.
    public var origin: String?

    public init(id: String = UUID().uuidString, name: String, kind: ImportKind, sampleRate: Int, speakers: Int,
                bytes: Int64, source: String, addedAt: Date = Date(), modelFile: String? = nil, tokensFile: String? = nil,
                lexiconFile: String? = nil, origin: String? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.sampleRate = sampleRate
        self.speakers = speakers
        self.bytes = bytes
        self.source = source
        self.addedAt = addedAt
        self.modelFile = modelFile
        self.tokensFile = tokensFile
        self.lexiconFile = lexiconFile
        self.origin = origin
    }
}

/// Why something can't be imported, in plain words (the audience is beginners, not model people).
public enum ImportProblem: Error, Equatable, Sendable {
    case empty
    case pytorch
    case gguf
    case coreML
    case bareSafetensors
    case unrecognized
    case notPiperONNX
    case alreadyInApp(String)
    case severalVoices(Int)
    case notEnglish(String)
    case notPhonemeBased
    case badPiperConfig
    case zonosFilesMissing([String])
    case zonosFormat
    case tooLarge(Int64)
    case badLink
    case notFound
    case gated
    case busy
    case offline
    case damagedDownload
    case alreadyImported(String)
    /// The model's kind is known, but this build of the app has no engine for it.
    case engineMissing(ImportKind)
    /// A Piper voice whose sound list lacks sounds English needs.
    case missingSounds
    /// A Hugging Face link to a dataset, Space or collection.
    case notAModelLink
    /// The voice loads, but its test sentence came out as noise or silence.
    case onlyNoise

    public var message: String {
        let works = "English Piper voices work here."
        switch self {
        case .empty:
            return "Nothing that can be used was found at that link."
        case .pytorch:
            return "This model is made to run on a computer with a graphics card, so it can't run in the app. \(works)"
        case .gguf:
            return "This model file (.gguf) is made for other apps, so it can't run here. \(works)"
        case .coreML:
            return "This model needs its own app to run, so it can't be added here. \(works)"
        case .bareSafetensors:
            return "This model can't run in the app. \(works)"
        case .unrecognized:
            return "The app can't run this model. \(works)"
        case .notPiperONNX:
            return "This model isn't a Piper voice, so the app can't run it. \(works)"
        case .alreadyInApp(let name):
            return "\(name) is already built into the app. Pick it in the voice menu. Other copies of it can't be added."
        case .severalVoices(let n):
            return "This contains \(n) voices. Import one at a time: use the link to one voice's folder."
        case .notEnglish(let language):
            return "This voice is for \(language). The app reads English, so only English voices work."
        case .notPhonemeBased:
            return "This Piper voice reads letters instead of sounds, which the app doesn't support."
        case .badPiperConfig:
            return "The voice's settings file (.onnx.json) is damaged or incomplete."
        case .zonosFilesMissing(let files):
            return "Some ZONOS files are missing: \(files.joined(separator: ", "))."
        case .zonosFormat:
            return "This ZONOS3-Mini model isn't made for this app, so it can't be added."
        case .tooLarge(let bytes):
            return "This model is \(SizeFormatter.string(fromBytes: bytes)). The limit for imports is \(SizeFormatter.string(fromBytes: ImportInspector.maxBytes))."
        case .badLink:
            return "That doesn't look like a Hugging Face link. Paste a link like huggingface.co/owner/name."
        case .notFound:
            return "Nothing was found at that link. Check that it's typed right. Private models can't be added."
        case .gated:
            return "This model is private, or asks you to accept its terms on Hugging Face first, so the app can't download it."
        case .busy:
            return "Hugging Face isn't responding right now. Try again in a minute."
        case .offline:
            return "You're offline. Connect to the internet and try again."
        case .damagedDownload:
            return "A file didn't download correctly. Try again."
        case .alreadyImported(let name):
            return "You already added this voice. It's in your list as \(name)."
        case .engineMissing(let kind):
            return "This version of the app can't run a \(kind.displayName) yet."
        case .missingSounds:
            return "This voice doesn't have all the sounds English needs, so it can't read here."
        case .onlyNoise:
            return "This voice was tested and only makes noise, so it wasn't added. Try another one."
        case .notAModelLink:
            return "That link isn't a voice model. Paste the link to a model, like huggingface.co/owner/name."
        }
    }

    /// The problem behind a Hugging Face HTTP status, or nil when the status is fine.
    public static func forHTTPStatus(_ status: Int) -> ImportProblem? {
        switch status {
        case 200..<300: return nil
        case 403: return .gated
        // Hugging Face answers 401 for repos that don't exist as well as private ones.
        case 401, 404, 410: return .notFound
        default: return .busy
        }
    }
}

/// One voice found at a link that holds several, for the user to pick.
public struct ImportChoice: Identifiable, Equatable, Sendable {
    public var id: String { modelFile }
    /// "Amy"
    public var name: String
    /// "American English · high quality · 114 MB"
    public var detail: String
    public var modelFile: String
    /// The files that make up this voice (paths as given).
    public var files: [String]
    public var bytes: Int64
    /// The file or folder name says it's English. Otherwise its files have to be looked at before it's offered.
    public var isNamedEnglish: Bool
}

/// What to do after looking at a link's file names (before reading or downloading anything).
public enum ImportStep: Equatable, Sendable {
    /// Carry on with these files.
    case use([String])
    /// Several voices: ask which one.
    case choose([ImportChoice])
    case problem(ImportProblem)
}

/// What to keep from a set of files, and how to set it up.
public struct ImportPlan: Equatable, Sendable {
    public var kind: ImportKind
    public var name: String
    public var sampleRate: Int
    public var speakers: Int
    /// Paths (relative to the import root) to keep or download.
    public var files: [String]
    public var bytes: Int64
    public var modelFile: String
    public var tokensFile: String?
    /// Raw Piper voice: tokens.txt and the .onnx metadata still need writing (PiperConversion).
    public var piperConfigFile: String?
}

public enum ImportInspector {
    /// Largest import accepted. Larger models won't fit in a phone's memory next to the app.
    public static let maxBytes: Int64 = 3_500_000_000
    static let defaultZonosName = "ZONOS3-Mini (imported)"

    // MARK: First look (names and sizes only)

    /// Decide from names alone what a link or a picked folder holds, so nothing is downloaded or read for
    /// links that can't work, and a folder of many voices becomes a list to pick from.
    /// - Several Piper voices: English ones only; the same voice in several qualities counts once (best quality,
    ///   full precision); one left is used directly, more become choices.
    /// - `repo` ("owner/name") lets links to models the app already has (Kokoro, VoxCPM2, ZONOS) say so.
    public static func firstStep(files: [String: Int64], repo: String? = nil) -> ImportStep {
        let paths = files.keys.filter { !isIgnored($0) }.sorted()
        guard !paths.isEmpty else { return .problem(.empty) }
        let voices = piperVoices(paths: paths, files: files)
        if voices.isEmpty {
            let zonosSwift = paths.contains { $0.hasSuffix("lm/model.safetensors") }
                && paths.contains { $0.hasSuffix("codec/model.safetensors") }
            if zonosSwift { return .use(paths) }
            if let family = repo.flatMap(builtInFamily) { return .problem(.alreadyInApp(family)) }
            return .use(paths)
        }
        let english = voices.filter { $0.language.map { $0.hasPrefix("en") } ?? true }
        guard let first = english.first else {
            return .problem(.notEnglish(languageName(voices[0].language ?? "")))
        }
        if english.count == 1 { return .use(first.choice.files) }
        return .choose(english.map(\.choice))
    }

    /// `firstStep` for files that are already here: voices whose settings rule them out aren't offered.
    public static func firstStep(files: [String: Int64], read: (String) -> String?) -> ImportStep {
        guard case .choose(let choices) = firstStep(files: files) else { return firstStep(files: files) }
        return narrowed(choices.map { choice in
            let own = files.filter { choice.files.contains($0.key) }
            if case .failure(let problem) = inspect(files: own, read: read) { return (choice, problem) }
            return (choice, nil)
        })
    }

    /// The step left once each choice was checked (nil = it works): nothing that can't work is offered.
    static func narrowed(_ checked: [(ImportChoice, ImportProblem?)]) -> ImportStep {
        let good = checked.filter { $0.1 == nil }.map(\.0)
        if good.count > 1 { return .choose(good) }
        if let only = good.first { return .use(only.files) }
        return .problem(checked.first?.1 ?? .empty)
    }

    /// True when the settings files matter for deciding: a model with no .onnx file (and no ZONOS folder) is refused
    /// by its file names alone, so nothing is fetched for it.
    static func needsTexts(_ paths: some Sequence<String>) -> Bool {
        paths.contains { $0.lowercased().hasSuffix(".onnx") || $0.hasSuffix("lm/model.safetensors") }
    }

    /// Small text files to fetch before `inspect` (settings files only), for the files `firstStep` kept.
    public static func textsToRead(files: [String: Int64], limit: Int = 20) -> [String] {
        let wanted = files.keys.filter { path in
            let name = (path as NSString).lastPathComponent
            return (name == "config.json" || name.hasSuffix(".onnx.json")) && (files[path] ?? 0) <= 3_000_000
        }
        // Shallow files first: a model's own config.json sits at its root.
        return Array(wanted.sorted { ($0.split(separator: "/").count, $0) < ($1.split(separator: "/").count, $1) }.prefix(limit))
    }

    /// Models built into the app, recognized from a repo's name.
    static func builtInFamily(_ repo: String) -> String? {
        let name = repo.split(separator: "/").last.map { $0.lowercased() } ?? ""
        if name.contains("kokoro") { return "Kokoro" }
        if name.contains("voxcpm2") { return "VoxCPM2" }
        if name.contains("caramel-2") { return "Caramel 2" }
        if name.contains("phonon-31m-en") { return "Phonon" }
        return nil
    }

    /// "German" for "de" or "de_DE".
    static func languageName(_ code: String) -> String {
        let language = String(code.prefix { $0 != "_" && $0 != "-" })
        guard !language.isEmpty else { return "another language" }
        return Locale(identifier: "en_US").localizedString(forLanguageCode: language) ?? language
    }

    private struct FoundVoice {
        var key: String
        var language: String?
        var quality: Int
        var precision: Int
        var choice: ImportChoice
    }

    private static let qualityRank = ["x_low": 0, "low": 1, "medium": 2, "high": 3]

    /// Piper voices among `paths`: a .onnx with its .onnx.json, or a converted one with tokens.txt beside it.
    /// One per voice, best quality first.
    private static func piperVoices(paths: [String], files: [String: Int64]) -> [FoundVoice] {
        let set = Set(paths)
        var best: [String: FoundVoice] = [:]
        for model in paths where (model as NSString).pathExtension.lowercased() == "onnx" {
            let dir = (model as NSString).deletingLastPathComponent
            let join = { (n: String) in dir.isEmpty ? n : dir + "/" + n }
            var voiceFiles = [model]
            if set.contains(model + ".json") {
                voiceFiles.append(model + ".json")
            } else if set.contains(join("tokens.txt")) {
                voiceFiles.append(join("tokens.txt"))
            } else {
                continue
            }
            // "en_US-amy-medium.int8" → precision variant of "en_US-amy-medium"
            var stem = ((model as NSString).lastPathComponent as NSString).deletingPathExtension
            var precision = 0
            if let r = stem.range(of: #"[._-](int8|uint8|fp16|quantized|q8)$"#, options: [.regularExpression, .caseInsensitive]) {
                stem.removeSubrange(r)
                precision = 1
            }
            let parts = stem.split(separator: "-").map(String.init)
            let localePattern = #"^[a-z]{2,3}_[A-Z]{2}$"#
            var language = dir.split(separator: "/").map(String.init)
                .first { $0.range(of: localePattern, options: .regularExpression) != nil }
            var speaker = stem
            var quality = 2
            var qualityName: String?
            if parts.count == 3, parts[0].range(of: localePattern, options: .regularExpression) != nil {
                language = parts[0]
                speaker = parts[1]
                quality = qualityRank[parts[2]] ?? 2
                qualityName = parts[2].replacingOccurrences(of: "_", with: " ")
            }
            let key = language.map { $0 + "-" + speaker } ?? dir + "/" + stem
            let bytes = voiceFiles.reduce(Int64(0)) { $0 + (files[$1] ?? 0) }
            var detail: [String] = []
            switch language {
            case "en_US": detail.append("American English")
            case "en_GB": detail.append("British English")
            case let code?: detail.append(languageName(code))
            case nil: break
            }
            if let qualityName { detail.append(qualityName + " quality") }
            detail.append(SizeFormatter.string(fromBytes: bytes))
            // Every voice's file can be called "model.onnx": its folder tells them apart.
            let folder = (dir as NSString).lastPathComponent
            let name = prettyName(speaker.lowercased() == "model" && !folder.isEmpty ? folder : speaker)
            let found = FoundVoice(key: key, language: language, quality: quality, precision: precision,
                                   choice: ImportChoice(name: name, detail: detail.joined(separator: " · "),
                                                        modelFile: model, files: voiceFiles, bytes: bytes,
                                                        isNamedEnglish: language?.hasPrefix("en") == true))
            if let current = best[key], (current.quality, -current.precision) >= (found.quality, -found.precision) { continue }
            best[key] = found
        }
        return best.values.sorted { ($0.language ?? "", $0.choice.name) < ($1.language ?? "", $1.choice.name) }
    }

    // MARK: Full look (after reading the settings files)

    /// Decide what `files` (relative path → size) are. `read` returns a small text file's contents.
    public static func inspect(files: [String: Int64], read: (String) -> String?) -> Result<ImportPlan, ImportProblem> {
        let paths = files.keys.filter { !isIgnored($0) }.sorted()
        guard !paths.isEmpty else { return .failure(.empty) }
        func ext(_ p: String) -> String { (p as NSString).pathExtension.lowercased() }
        func name(_ p: String) -> String { (p as NSString).lastPathComponent }

        // ZONOS3 Swift folder: config.json with our format marker.
        if let config = paths.first(where: { name($0) == "config.json" }),
           let text = read(config), text.contains("\"format\""), text.contains("zonos3-mlx-swift") {
            return inspectZonos(configPath: config, configText: text, files: files)
        }

        // Piper / sherpa-onnx VITS: one .onnx voice.
        let onnx = paths.filter { ext($0) == "onnx" }
        if onnx.count > 1 {
            let piperLike = onnx.filter { model in
                let dir = (model as NSString).deletingLastPathComponent
                return files[model + ".json"] != nil || files[dir.isEmpty ? "tokens.txt" : dir + "/tokens.txt"] != nil
            }
            return .failure(piperLike.count > 1 ? .severalVoices(piperLike.count) : .notPiperONNX)
        }
        if let model = onnx.first {
            let dir = (model as NSString).deletingLastPathComponent
            let join = { (n: String) in dir.isEmpty ? n : dir + "/" + n }
            if let config = paths.first(where: { $0 == model + ".json" }) ?? paths.first(where: { $0 == join("config.json") }) {
                return inspectPiper(model: model, config: config, files: files, read: read)
            }
            if let tokens = paths.first(where: { $0 == join("tokens.txt") }) {
                // Already converted for sherpa-onnx (e.g. the vits-piper-* downloads). Skip espeak-ng-data.
                let keep = [model, tokens]
                return check(ImportPlan(kind: .piper, name: displayName(fromFile: model), sampleRate: 0, speakers: 1,
                                        files: keep, bytes: keep.reduce(0) { $0 + (files[$1] ?? 0) },
                                        modelFile: model, tokensFile: tokens, piperConfigFile: nil))
            }
            return .failure(.notPiperONNX)
        }

        let exts = Set(paths.map(ext))
        if !exts.isDisjoint(with: ["pth", "pt", "ckpt", "bin"]) { return .failure(.pytorch) }
        if exts.contains("gguf") { return .failure(.gguf) }
        if !exts.isDisjoint(with: ["mlpackage", "mlmodelc", "mlmodel"]) || paths.contains(where: { $0.contains(".mlpackage/") || $0.contains(".mlmodelc/") }) {
            return .failure(.coreML)
        }
        if exts.contains("safetensors") { return .failure(.bareSafetensors) }
        return .failure(.unrecognized)
    }

    private static func inspectPiper(model: String, config: String, files: [String: Int64],
                                     read: (String) -> String?) -> Result<ImportPlan, ImportProblem> {
        guard let text = read(config) else { return .failure(.badPiperConfig) }
        // A config.json beside an .onnx can belong to any ONNX model (Kitten, Kokoro...): only Piper's has this.
        if !config.hasSuffix(".onnx.json"), !text.contains("phoneme_id_map") { return .failure(.notPiperONNX) }
        guard let info = try? PiperConfig(json: Data(text.utf8)) else { return .failure(.badPiperConfig) }
        if let other = info.otherLanguage { return .failure(.notEnglish(other)) }
        if info.phonemeType != "espeak" { return .failure(.notPhonemeBased) }
        let keep = [model, config]
        var name = displayName(fromFile: model)
        if let dataset = info.dataset, !dataset.isEmpty {
            name = prettyName(dataset)
            if let quality = info.quality { name += " (\(quality))" }
        }
        return check(ImportPlan(kind: .piper, name: name, sampleRate: info.sampleRate, speakers: max(1, info.speakers),
                                files: keep, bytes: keep.reduce(0) { $0 + (files[$1] ?? 0) },
                                modelFile: model, tokensFile: nil, piperConfigFile: config))
    }

    private static func inspectZonos(configPath: String, configText: String, files: [String: Int64]) -> Result<ImportPlan, ImportProblem> {
        guard let doc = try? JSONSerialization.jsonObject(with: Data(configText.utf8)) as? [String: Any],
              let table = doc["files"] as? [String: Any] else { return .failure(.zonosFormat) }
        let root = (configPath as NSString).deletingLastPathComponent
        let join = { (n: String) in root.isEmpty ? n : root + "/" + n }
        var required = ["lm/model.safetensors", "codec/model.safetensors", "tokenizer.json"]
        for key in table.keys where !required.contains(key) { required.append(key) }
        let missing = required.filter { files[join($0)] == nil }
        if !missing.isEmpty { return .failure(.zonosFilesMissing(missing)) }
        var keep = [configPath] + required.map(join)
        for optional in ["voices.json"] where files[join(optional)] != nil { keep.append(join(optional)) }
        let name = root.isEmpty ? defaultZonosName : (root as NSString).lastPathComponent
        return check(ImportPlan(kind: .zonos3, name: name, sampleRate: 44_100, speakers: 0, files: keep,
                                bytes: keep.reduce(0) { $0 + (files[$1] ?? 0) },
                                modelFile: join("lm/model.safetensors"), tokensFile: nil, piperConfigFile: nil))
    }

    private static func check(_ plan: ImportPlan) -> Result<ImportPlan, ImportProblem> {
        plan.bytes > maxBytes ? .failure(.tooLarge(plan.bytes)) : .success(plan)
    }

    /// Files that never matter: docs, images, git and macOS clutter, espeak data (the app uses a lexicon).
    static func isIgnored(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        if name.hasPrefix(".") || path.contains("__MACOSX/") || path.hasPrefix("espeak-ng-data/") || path.contains("/espeak-ng-data/") {
            return true
        }
        let ext = (name as NSString).pathExtension.lowercased()
        return ["md", "txt", "png", "jpg", "jpeg", "gif", "wav", "mp3", "pdf", "html"].contains(ext)
            && name != "tokens.txt"
    }

    /// "reza_ibrahim" → "Reza Ibrahim"
    static func prettyName(_ raw: String) -> String {
        raw.split(whereSeparator: { $0 == "_" || $0 == " " })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// "en_US-amy-medium.onnx" → "Amy (medium)"; anything else → the file name without extension.
    static func displayName(fromFile path: String) -> String {
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let parts = stem.split(separator: "-").map(String.init)
        if parts.count == 3, parts[0].contains("_") {
            return prettyName(parts[1]) + " (\(parts[2].replacingOccurrences(of: "_", with: " ")))"
        }
        return stem
    }
}

// MARK: - Piper conversion (on device, no Python)

/// The parts of a Piper `.onnx.json` the app needs.
public struct PiperConfig: Equatable, Sendable {
    public var sampleRate: Int
    public var speakers: Int
    public var espeakVoice: String
    public var languageFamily: String
    public var languageName: String
    public var phonemeType: String
    public var dataset: String?
    public var quality: String?
    /// Phoneme → first ID, sorted by ID.
    public var phonemeIDs: [(String, Int)]
    /// Sound pairs the voice was trained to see as one unit (Piper 1.5+), e.g. ["a", "ɪ"].
    public var vowelClusters: [[String]]

    public static func == (a: PiperConfig, b: PiperConfig) -> Bool {
        a.sampleRate == b.sampleRate && a.speakers == b.speakers && a.espeakVoice == b.espeakVoice &&
            a.phonemeIDs.map(\.0) == b.phonemeIDs.map(\.0) && a.phonemeIDs.map(\.1) == b.phonemeIDs.map(\.1)
    }

    public init(json: Data) throws {
        guard let doc = try JSONSerialization.jsonObject(with: json) as? [String: Any],
              let audio = doc["audio"] as? [String: Any], let rate = (audio["sample_rate"] as? NSNumber)?.intValue,
              let map = doc["phoneme_id_map"] as? [String: Any], !map.isEmpty else {
            throw ImportProblem.badPiperConfig
        }
        // Numbers no real voice has: a damaged or made-up file, which would stop the app later.
        let count = (doc["num_speakers"] as? NSNumber)?.intValue ?? 1
        guard PiperFileCheck.sampleRates.contains(rate), count == 0 || PiperFileCheck.speakerCounts.contains(count) else {
            throw ImportProblem.badPiperConfig
        }
        sampleRate = rate
        quality = audio["quality"] as? String
        speakers = max(1, count)
        espeakVoice = (doc["espeak"] as? [String: Any])?["voice"] as? String ?? ""
        let language = doc["language"] as? [String: Any]
        languageFamily = language?["family"] as? String ?? String(espeakVoice.prefix(2))
        languageName = language?["name_english"] as? String ?? languageFamily
        if languageName.isEmpty || languageName == languageFamily { languageName = ImportInspector.languageName(languageFamily) }
        phonemeType = doc["phoneme_type"] as? String ?? "espeak"
        dataset = doc["dataset"] as? String
        vowelClusters = (doc["vowel_clusters"] as? [[String]]) ?? []
        var pairs: [(String, Int)] = []
        for (symbol, value) in map {
            guard let ids = value as? [NSNumber], let first = ids.first else { throw ImportProblem.badPiperConfig }
            pairs.append((symbol, first.intValue))
        }
        // JSONSerialization loses key order; sort by ID so tokens.txt is stable.
        phonemeIDs = pairs.sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 < $1.0 }
    }
}

extension PiperConfig {
    /// The language's name when the voice isn't English, else nil. The espeak voice decides which sounds it learned, so
    /// it counts even when the language entry says English (often left as it was in a copied settings file).
    var otherLanguage: String? {
        if languageFamily.lowercased() != "en" { return languageName }
        if !espeakVoice.isEmpty, !espeakVoice.lowercased().hasPrefix("en") { return ImportInspector.languageName(espeakVoice) }
        return nil
    }
}

public enum PiperConversion {
    /// sherpa-onnx reads one character per token, but newer Piper voices also have multi-letter units ("aɪ").
    /// Each of those gets a private-use stand-in character, used in both tokens.txt and the voice's own lexicon.
    public static func standIns(_ config: PiperConfig) -> [String: String] {
        let multi = config.phonemeIDs.map(\.0).filter { $0.unicodeScalars.count > 1 }.sorted()
        var out: [String: String] = [:]
        // The private-use area has room for 6,400; real voices have a few dozen.
        for (i, symbol) in multi.prefix(6_400).enumerated() {
            if let scalar = Unicode.Scalar(0xE000 + UInt32(i)) { out[symbol] = String(Character(scalar)) }
        }
        return out
    }

    /// True when the shared English lexicon has to be rewritten for this voice (it uses sound pairs).
    public static func needsOwnLexicon(_ config: PiperConfig) -> Bool {
        let standIns = standIns(config)
        return config.vowelClusters.contains { standIns[$0.joined()] != nil }
    }

    /// tokens.txt for sherpa-onnx: one "symbol id" line per phoneme (as in sherpa-onnx's own script).
    public static func tokens(_ config: PiperConfig) -> String {
        let standIns = standIns(config)
        // Lines sherpa-onnx can't read are left out (SoundList). Without the marks every voice needs, the raw lines
        // stay, and PiperFileCheck refuses the voice.
        let pairs = config.phonemeIDs.map { (standIns[$0.0] ?? $0.0, $0.1) }
        return SoundList(pairs)?.text ?? pairs.map { "\($0.0) \($0.1)\n" }.joined()
    }

    /// One lexicon line ("word || p h o n e s") with this voice's sound pairs joined into their stand-ins.
    public static func lexiconLine(_ line: Substring, pairs: [String: String]) -> String {
        guard !line.hasPrefix("#"), let bar = line.range(of: "||") else { return String(line) }
        let phones = line[bar.upperBound...].split(separator: " ").map(String.init)
        var out: [String] = []
        var i = 0
        while i < phones.count {
            if i + 1 < phones.count, let joined = pairs[phones[i] + "\u{0}" + phones[i + 1]] {
                out.append(joined); i += 2
            } else {
                out.append(phones[i]); i += 1
            }
        }
        return line[..<bar.upperBound] + " " + out.joined(separator: " ")
    }

    /// The sound pairs ("a" + "ɪ") a voice treats as one unit, keyed for `lexiconLine(_:pairs:)`.
    public static func pairs(_ config: PiperConfig) -> [String: String] {
        let standIns = standIns(config)
        var pairs: [String: String] = [:]
        for cluster in config.vowelClusters where cluster.count == 2 {
            if let s = standIns[cluster.joined()] { pairs[cluster[0] + "\u{0}" + cluster[1]] = s }
        }
        return pairs
    }

    /// The shared English lexicon rewritten for a voice that uses sound pairs.
    public static func lexicon(_ shared: String, for config: PiperConfig) -> String {
        let pairs = pairs(config)
        var out = ""
        out.reserveCapacity(shared.utf8.count)
        for line in shared.split(separator: "\n", omittingEmptySubsequences: false) {
            out += lexiconLine(line, pairs: pairs)
            out += "\n"
        }
        return out
    }

    /// The metadata sherpa-onnx reads from a Piper model, as in sherpa-onnx's conversion script.
    public static func metadata(_ config: PiperConfig) -> [(String, String)] {
        [("model_type", "vits"), ("comment", "piper"), ("language", config.languageName),
         ("voice", config.espeakVoice), ("has_espeak", "1"), ("n_speakers", String(config.speakers)),
         ("sample_rate", String(config.sampleRate))]
    }

    /// Bytes to append to the end of a `.onnx` file to add `metadata` as ModelProto.metadata_props (field 14).
    /// Appending works because a protobuf message followed by more fields parses as one merged message.
    public static func metadataPatch(_ entries: [(String, String)]) -> Data {
        var out = Data()
        for (key, value) in entries {
            var entry = Data()
            entry.append(0x0A); appendVarint(UInt64(key.utf8.count), to: &entry); entry.append(contentsOf: Array(key.utf8))
            entry.append(0x12); appendVarint(UInt64(value.utf8.count), to: &entry); entry.append(contentsOf: Array(value.utf8))
            out.append(0x72) // field 14, length-delimited
            appendVarint(UInt64(entry.count), to: &out)
            out.append(entry)
        }
        return out
    }

    /// Convert a raw Piper voice in place: writes tokens.txt (and lexicon.txt when the voice needs its own)
    /// next to the model, and appends the metadata to the .onnx file.
    /// `sharedLexicon` is the English lexicon the app downloads once.
    @discardableResult
    public static func convert(model: URL, config: URL, sharedLexicon: URL) throws -> (tokens: URL, lexicon: URL?) {
        let info = try PiperConfig(json: Data(contentsOf: config))
        let folder = model.deletingLastPathComponent()
        let tokensURL = folder.appendingPathComponent("tokens.txt")
        try tokens(info).write(to: tokensURL, atomically: true, encoding: .utf8)
        var lexiconURL: URL?
        if needsOwnLexicon(info) {
            let url = folder.appendingPathComponent("lexicon.txt")
            try lexicon(String(contentsOf: sharedLexicon, encoding: .utf8), for: info).write(to: url, atomically: true, encoding: .utf8)
            lexiconURL = url
        }
        let handle = try FileHandle(forWritingTo: model)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: metadataPatch(metadata(info)))
        return (tokensURL, lexiconURL)
    }

    static func appendVarint(_ value: UInt64, to data: inout Data) {
        var v = value
        while v >= 0x80 { data.append(UInt8(v & 0x7F) | 0x80); v >>= 7 }
        data.append(UInt8(v))
    }
}

// MARK: - Hugging Face links

public struct HFLocation: Equatable, Sendable {
    public var repo: String
    public var revision: String
    /// Folder inside the repo ("" = whole repo).
    public var folder: String

    public var source: RemoteSource {
        let pattern = folder.isEmpty ? "*" : folder + "/*"
        return RemoteSource(repo: repo, revision: revision, patterns: [pattern])
    }

    /// What to say about a link `parse` can't use.
    public static func problem(with input: String) -> ImportProblem {
        let first = path(input)?.split(separator: "/").first.map(String.init) ?? ""
        return ["datasets", "spaces", "collections", "papers", "docs", "blog"].contains(first) ? .notAModelLink : .badLink
    }

    /// The part after "huggingface.co/", or nil for a link to another website.
    private static func path(_ input: String) -> String? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let q = s.firstIndex(where: { $0 == "?" || $0 == "#" }) { s = String(s[..<q]) }
        guard let site = s.range(of: #"^(https?://)?(www\.)?(huggingface\.co|hf\.co)/"#, options: [.regularExpression, .caseInsensitive]) else {
            return s.contains("://") ? nil : s
        }
        return String(s[site.upperBound...])
    }

    /// Accepts "owner/name", "huggingface.co/owner/name", ".../tree/<rev>/<folder>",
    /// ".../blob/<rev>/<file>" and ".../resolve/<rev>/<file>" (a file link means its folder).
    public static func parse(_ input: String) -> HFLocation? {
        guard let s = path(input) else { return nil }
        // Links copied from a browser write spaces and accents as "%20": turn them back into the real folder name.
        var parts = s.split(separator: "/").map { $0.removingPercentEncoding ?? String($0) }
        guard parts.allSatisfy({ !$0.contains("/") }) else { return nil }
        if parts.first == "models" { parts.removeFirst() }
        if ["datasets", "spaces"].contains(parts.first ?? "") { return nil }
        // Plain ASCII only: these go straight into web addresses, and anything else could make a broken one.
        // Owner names have no dots: "example.com/page" is another website.
        guard parts.count >= 2, parts[0].range(of: #"^[A-Za-z0-9][A-Za-z0-9_-]*$"#, options: .regularExpression) != nil,
              parts[1].range(of: #"^[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil,
              parts.allSatisfy({ ImportPaths.isSafeRelative($0) }) else { return nil }
        let repo = parts[0] + "/" + parts[1]
        guard parts.count >= 4, ["tree", "blob", "resolve"].contains(parts[2]) else {
            return parts.count == 2 ? HFLocation(repo: repo, revision: "main", folder: "") : nil
        }
        guard parts[3].range(of: #"^[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil else { return nil }
        var rest = Array(parts[4...])
        if parts[2] != "tree", !rest.isEmpty { rest.removeLast() } // a file: use its folder
        return HFLocation(repo: repo, revision: parts[3], folder: rest.joined(separator: "/"))
    }
}

// MARK: - Your own voice
//
// Made from a 20–30 second recording (tested with real speakers, docs/VOICE-CLONING.md):
// - VoxCPM2 speaks from the recording itself plus what was said in it (its transcript): as close to the person as
//   another real clip of them. Needs the recording kept on the device.
// - ZONOS3-Mini speaks from a 192-number voice print of it: a bit less close, but runs on phones VoxCPM2 doesn't fit.

public struct CustomVoice: Codable, Identifiable, Equatable, Sendable {
    public static let embeddingSize = 192
    public static let idPrefix = "custom-"
    /// Shortest usable recording, the range the app asks for, and what's kept.
    public static let minSeconds = 10.0
    public static let recommendedSeconds = 20.0...30.0
    public static let maxSeconds = 30.0

    public var id: String
    public var name: String
    /// ZONOS3-Mini voice print. Empty until made (it needs ZONOS3-Mini downloaded).
    public var embedding: [Float]
    public var createdAt: Date
    /// The recording (first 30 s, mono 44.1 kHz WAV) in the voice recordings folder. Used by VoxCPM2.
    public var recordingFile: String?
    /// What was said in the recording (on-device speech recognition). Lets VoxCPM2 copy the voice more closely.
    public var transcript: String?

    public init(id: String = CustomVoice.idPrefix + UUID().uuidString.lowercased(), name: String,
                embedding: [Float] = [], createdAt: Date = Date(), recordingFile: String? = nil, transcript: String? = nil) {
        self.id = id
        self.name = name
        self.embedding = embedding
        self.createdAt = createdAt
        self.recordingFile = recordingFile
        self.transcript = transcript
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        embedding = try c.decodeIfPresent([Float].self, forKey: .embedding) ?? []
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        recordingFile = try c.decodeIfPresent(String.self, forKey: .recordingFile)
        transcript = try c.decodeIfPresent(String.self, forKey: .transcript)
    }

    /// Has a usable ZONOS3-Mini voice print.
    public var hasVoicePrint: Bool {
        embedding.count == Self.embeddingSize && embedding.allSatisfy(\.isFinite) && embedding.contains { $0 != 0 }
    }

    /// VoxCPM2 can use it (the recording is kept).
    public var hasRecording: Bool { recordingFile?.isEmpty == false }

    public var isValid: Bool { hasVoicePrint || hasRecording }

    /// A short, plain message about the recording's length, or nil when it's fine.
    public static func lengthProblem(seconds: Double) -> String? {
        if seconds < minSeconds {
            return "The recording is too short. Use at least \(Int(minSeconds)) seconds of clear speech, 20 to 30 is best."
        }
        return nil // longer recordings are fine: only the first 30 seconds are kept
    }

    /// A plain hint while recording, by how long it is so far.
    public static func recordingHint(seconds: Double) -> String {
        switch seconds {
        case ..<minSeconds: return "\(Int(minSeconds)) seconds minimum"
        case ..<recommendedSeconds.lowerBound: return "20 to 30 seconds is best"
        case ..<maxSeconds: return "Tap Stop when you're done"
        default: return "30 second limit reached"
        }
    }

    /// What to read aloud. About 25 seconds at a normal pace, with a mix of sounds.
    public static let readingScript = """
    Hi, this is my voice. I'm recording a short sample so the app can learn how I sound. \
    I like long walks, good coffee, and a quiet morning before the day gets busy. \
    Some days I read the news, and other days I just listen to music and think. \
    Thanks for listening, and let's see how well this works.
    """
}

/// All custom voices, stored in one small JSON file.
public struct CustomVoiceLibrary: Codable, Equatable, Sendable {
    public var voices: [CustomVoice] = []

    public init(voices: [CustomVoice] = []) { self.voices = voices }

    public static func load(from url: URL) -> CustomVoiceLibrary {
        guard let data = try? Data(contentsOf: url),
              let lib = try? JSONDecoder().decode(CustomVoiceLibrary.self, from: data) else { return CustomVoiceLibrary() }
        return CustomVoiceLibrary(voices: lib.voices.filter(\.isValid))
    }

    private enum CodingKeys: String, CodingKey { case voices }

    /// One damaged entry doesn't take the others with it.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        voices = try c.decode([Lossy<CustomVoice>].self, forKey: .voices).compactMap(\.value)
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        SafeFile.keepIfUnreadable(url, as: CustomVoiceLibrary.self)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    /// A name that isn't taken yet: "Mum", "Mum 2", ...
    public func uniqueName(_ wanted: String) -> String {
        let base = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = base.isEmpty ? "My voice" : String(base.prefix(40))
        let taken = Set(voices.map(\.name))
        if !taken.contains(name) { return name }
        var n = 2
        while taken.contains("\(name) \(n)") { n += 1 }
        return "\(name) \(n)"
    }
}


// MARK: - Safe file names

public enum ImportPaths {
    /// True for a plain relative path such as "en/amy/model.onnx". False for anything that could write outside the
    /// import folder: an absolute path, "..", ".", empty parts, backslashes or control characters. File names come
    /// from Hugging Face listings and picked folders, so they're checked before any file is written.
    public static func isSafeRelative(_ path: String) -> Bool {
        guard !path.isEmpty, path.count < 1024, !path.hasPrefix("/"), !path.hasPrefix("~") else { return false }
        if path.unicodeScalars.contains(where: { $0.value < 0x20 || $0 == "\\" || $0 == "\u{7F}" }) { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { part in
            !part.isEmpty && part != "." && part != ".."
        }
    }
}
