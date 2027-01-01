import Foundation
import Observation
import TTSCore

/// User choices that persist between launches.
@Observable
final class AppSettings {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let savedModel = defaults.string(forKey: Keys.model).flatMap(ModelID.init(rawValue:)) ?? .kokoro
        selectedModel = EngineRegistry.isIncluded(savedModel) ? savedModel : .kokoro
        speed = defaults.object(forKey: Keys.speed) as? Double ?? 1.0
        exportFormat = AudioExporter.usable(defaults.string(forKey: Keys.export).flatMap(ExportFormat.init(rawValue:)) ?? .default)
        exportSampleRate = ExportSampleRate(rawValue: defaults.integer(forKey: Keys.exportRate)) ?? .default
        wifiOnlyDownloads = defaults.object(forKey: Keys.wifiOnly) as? Bool ?? true
        startedWithProDefault = defaults.bool(forKey: Keys.proDefault)
        hasSeenOnboarding = defaults.bool(forKey: Keys.onboarding)
        offersExample = !defaults.bool(forKey: Keys.onboarding)
        favoriteVoices = Self.currentKeys(defaults.stringArray(forKey: Keys.favorites) ?? [])
        recentVoices = Self.currentKeys(defaults.stringArray(forKey: Keys.recents) ?? [])
        completedReadings = defaults.integer(forKey: Keys.completed)
        selectedImportID = defaults.string(forKey: Keys.importID)
        importVoices = defaults.dictionary(forKey: Keys.importVoices) as? [String: String] ?? [:]

        var precisions: [ModelID: Precision] = [:]
        var voices: [ModelID: String] = [:]
        var speeds: [ModelID: Double] = [:]
        for model in ModelID.allCases {
            if let raw = defaults.string(forKey: Keys.precision(model)), let p = Precision(rawValue: raw),
               ModelCatalog.variant(model, p) != nil {
                precisions[model] = p
            }
            if let v = defaults.string(forKey: Keys.voice(model)) { voices[model] = VoiceCatalog.current(v, for: model) }
            let cps = defaults.double(forKey: Keys.charsPerSecond(model))
            if cps > 0 { speeds[model] = cps }
        }
        self.precisions = precisions
        self.voices = voices
        self.measuredSpeeds = speeds
        trialCredits = Self.loadCredits()
        longTextPass = SecureStore.data(for: Keys.longTextPass).flatMap { String(data: $0, encoding: .utf8) }
        defaults.removeObject(forKey: Keys.credits) // older builds kept them in UserDefaults, which is easy to edit
    }

    /// Ad tries live in the Keychain, not UserDefaults, so they can't be added by editing a settings file.
    private static func loadCredits() -> [ModelID: Int] {
        guard let data = SecureStore.data(for: Keys.credits),
              let decoded = try? JSONDecoder().decode([String: Int].self, from: data) else { return [:] }
        var credits: [ModelID: Int] = [:]
        for (k, v) in decoded { if let m = ModelID(rawValue: k), m.tier == .pro { credits[m] = clampCredits(v) } }
        return credits
    }

    /// Unused tries per model are capped, so a long run of ads can't be stored up.
    static let maxStoredCredits = 3

    /// No more ads to watch for this model until a try is used: another one would give nothing.
    func hasAllTries(for model: ModelID) -> Bool { (trialCredits[model] ?? 0) >= Self.maxStoredCredits }
    func addTry(for model: ModelID) { trialCredits[model] = Self.clampCredits((trialCredits[model] ?? 0) + 1) }

    private static func clampCredits(_ n: Int) -> Int { min(max(n, 0), maxStoredCredits) }

    var selectedModel: ModelID {
        didSet { defaults.set(selectedModel.rawValue, forKey: Keys.model) }
    }

    /// When set, Speak uses this imported model instead of `selectedModel` (Pro).
    var selectedImportID: String? {
        didSet { defaults.set(selectedImportID, forKey: Keys.importID) }
    }

    /// Chosen voice per imported model (a speaker number for Piper, a voice ID for ZONOS).
    private(set) var importVoices: [String: String] {
        didSet { defaults.set(importVoices, forKey: Keys.importVoices) }
    }

    func importVoice(for id: String) -> String? { importVoices[id] }
    func setImportVoice(_ voice: String?, for id: String) { importVoices[id] = voice }

    /// Choosing a built-in voice switches away from any imported model.
    func selectBuiltIn(_ model: ModelID, voice: String) {
        selectedImportID = nil
        selectedModel = model
        setVoice(voice, for: model)
    }

    var speed: Double {
        didSet { defaults.set(speed, forKey: Keys.speed) }
    }

    var exportFormat: ExportFormat {
        didSet { defaults.set(exportFormat.rawValue, forKey: Keys.export) }
    }

    var exportSampleRate: ExportSampleRate {
        didSet { defaults.set(exportSampleRate.rawValue, forKey: Keys.exportRate) }
    }

    var wifiOnlyDownloads: Bool {
        didSet { defaults.set(wifiOnlyDownloads, forKey: Keys.wifiOnly) }
    }

    /// Pro's best model was chosen for the person once, when it was first ready. After that it's up to them.
    var startedWithProDefault: Bool {
        didSet { defaults.set(startedWithProDefault, forKey: Keys.proDefault) }
    }

    var hasSeenOnboarding: Bool {
        didSet { defaults.set(hasSeenOnboarding, forKey: Keys.onboarding) }
    }

    /// The empty text box offers an example text. Only while the app is open for the first time (it started with the
    /// welcome screen), and only until there has been a text. Not saved, so later launches never offer it.
    var offersExample: Bool

    // MARK: Favorite and recent voices ("model:voice" keys)

    private(set) var favoriteVoices: [String] {
        didSet { defaults.set(favoriteVoices, forKey: Keys.favorites) }
    }

    /// Most recent first, at most 6.
    private(set) var recentVoices: [String] {
        didSet { defaults.set(recentVoices, forKey: Keys.recents) }
    }

    static func voiceKey(_ model: ModelID, _ voice: String) -> String { "\(model.rawValue):\(voice)" }

    /// Saved keys with today's voice IDs, each once.
    private static func currentKeys(_ keys: [String]) -> [String] {
        var seen = Set<String>()
        return keys.map { key in
            let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, let model = ModelID(rawValue: parts[0]) else { return key }
            return voiceKey(model, VoiceCatalog.current(parts[1], for: model))
        }.filter { seen.insert($0).inserted }
    }

    func isFavorite(_ model: ModelID, _ voice: String) -> Bool {
        favoriteVoices.contains(Self.voiceKey(model, voice))
    }

    func toggleFavorite(_ model: ModelID, _ voice: String) {
        let key = Self.voiceKey(model, voice)
        if let i = favoriteVoices.firstIndex(of: key) { favoriteVoices.remove(at: i) } else { favoriteVoices.append(key) }
    }

    /// Called when a reading starts with this voice.
    func noteUsed(_ model: ModelID, _ voice: String) {
        let key = Self.voiceKey(model, voice)
        recentVoices = Array(([key] + recentVoices.filter { $0 != key }).prefix(6))
    }

    func favorites(for model: ModelID) -> [String] { voiceIDs(in: favoriteVoices, for: model) }
    func recents(for model: ModelID) -> [String] { voiceIDs(in: recentVoices, for: model) }

    private func voiceIDs(in keys: [String], for model: ModelID) -> [String] {
        let prefix = "\(model.rawValue):"
        return keys.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }

    /// Finished readings so far. The app asks for an App Store rating after the 3rd (Apple decides if it shows).
    var completedReadings: Int {
        didSet { defaults.set(completedReadings, forKey: Keys.completed) }
    }

    /// Unused ad credits per Pro model (spec §7). Stored locally, per model.
    var trialCredits: [ModelID: Int] {
        didSet {
            let raw = Dictionary(uniqueKeysWithValues: trialCredits.map { ($0.key.rawValue, Self.clampCredits($0.value)) })
            SecureStore.set(try? JSONEncoder().encode(raw), for: Keys.credits)
        }
    }

    /// Fingerprint of the one text over the free limit that an ad opened (AccessPolicy.longTextPass). Kept until that
    /// text has been read to the end, also if the app closes in between.
    var longTextPass: String? {
        didSet { SecureStore.set(longTextPass.map { Data($0.utf8) }, for: Keys.longTextPass) }
    }

    private var precisions: [ModelID: Precision]
    private var voices: [ModelID: String]
    private var measuredSpeeds: [ModelID: Double]

    /// FP16 unless the user picked something else (spec §3).
    func precision(for model: ModelID) -> Precision {
        // A saved precision the model doesn't have falls back to the default.
        if let saved = precisions[model], ModelCatalog.variant(model, saved) != nil { return saved }
        return ModelCatalog.defaultPrecision(for: model)
    }

    func setPrecision(_ precision: Precision, for model: ModelID) {
        precisions[model] = precision
        defaults.set(precision.rawValue, forKey: Keys.precision(model))
    }

    func voice(for model: ModelID) -> String? { voices[model] }

    func setVoice(_ voice: String, for model: ModelID) {
        voices[model] = voice
        defaults.set(voice, forKey: Keys.voice(model))
    }

    /// Characters per second measured on this device, for time estimates.
    func charactersPerSecond(for model: ModelID) -> Double {
        measuredSpeeds[model] ?? Self.firstGuessSpeed(model)
    }

    func recordSpeed(_ charsPerSecond: Double, for model: ModelID) {
        let smoothed = 0.7 * charactersPerSecond(for: model) + 0.3 * charsPerSecond
        measuredSpeeds[model] = smoothed
        defaults.set(smoothed, forKey: Keys.charsPerSecond(model))
    }

    private static func firstGuessSpeed(_ model: ModelID) -> Double {
        switch model {
        case .kokoro: return 120
        case .zonos3Mini: return 25
        case .caramel2: return 14
        case .phonon: return 100
        case .voxcpm2: return 12
        }
    }

    private enum Keys {
        static let model = "selectedModel"
        static let speed = "speed"
        static let export = "exportFormat"
        static let exportRate = "exportSampleRate"
        static let wifiOnly = "wifiOnlyDownloads"
        static let proDefault = "startedWithProDefault"
        static let onboarding = "hasSeenOnboarding"
        static let favorites = "favoriteVoices"
        static let recents = "recentVoices"
        static let completed = "completedReadings"
        static let credits = "trialCredits"
        static let longTextPass = "longTextPass"
        static let importID = "selectedImportID"
        static let importVoices = "importVoices"
        static func precision(_ m: ModelID) -> String { "precision.\(m.rawValue)" }
        static func voice(_ m: ModelID) -> String { "voice.\(m.rawValue)" }
        static func charsPerSecond(_ m: ModelID) -> String { "charsPerSecond.\(m.rawValue)" }
    }
}
