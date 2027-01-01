/// Who may use which model right now (spec §7). Pure logic, so it's unit-tested.
public struct AccessPolicy: Sendable {
    /// Characters allowed in one ad-unlocked trial generation.
    public static let trialCharacterLimit = 500
    /// Characters the free model reads at a time without Pro.
    public static let freeCharacterLimit = 5_000

    public var ownsPro: Bool
    /// Unused ad credits per Pro model (1 credit = 1 generation, max 500 characters).
    public var trialCredits: [ModelID: Int]
    /// The one text over the free limit that an ad opened for the free model, as a fingerprint. Nil: none.
    public var longTextPass: String?

    public init(ownsPro: Bool, trialCredits: [ModelID: Int] = [:], longTextPass: String? = nil) {
        self.ownsPro = ownsPro
        self.trialCredits = trialCredits
        self.longTextPass = longTextPass
    }

    public enum Decision: Equatable, Sendable {
        /// Owned Pro, or the free model within the free limit or with a text an ad opened.
        case allowed
        /// Pro model on one ad credit. The text must fit the trial limit.
        case trial(characterLimit: Int)
        /// Text is longer than the trial allows.
        case trialTextTooLong(characterLimit: Int)
        /// Free model without Pro, and the text is over the free limit.
        case freeTextTooLong(characterLimit: Int)
        /// Needs Pro or an ad credit.
        case locked
    }

    /// `fingerprint` identifies the text, so a pass works only for the text the ad was watched for.
    public func decision(for model: ModelID, characterCount: Int, fingerprint: String? = nil) -> Decision {
        if ownsPro { return .allowed }
        if model.tier == .free {
            if let longTextPass, longTextPass == fingerprint { return .allowed }
            return characterCount > Self.freeCharacterLimit
                ? .freeTextTooLong(characterLimit: Self.freeCharacterLimit) : .allowed
        }
        guard (trialCredits[model] ?? 0) > 0 else { return .locked }
        if characterCount > Self.trialCharacterLimit {
            return .trialTextTooLong(characterLimit: Self.trialCharacterLimit)
        }
        return .trial(characterLimit: Self.trialCharacterLimit)
    }

    /// The most characters this model takes right now, or nil for no limit. For the counter under the text.
    public func characterLimit(for model: ModelID) -> Int? {
        if ownsPro { return nil }
        if model.tier == .free { return Self.freeCharacterLimit }
        return (trialCredits[model] ?? 0) > 0 ? Self.trialCharacterLimit : nil
    }

    /// The installed model files alone never unlock anything (spec §7: installed ≠ usable).
    public func canUse(_ model: ModelID) -> Bool {
        model.tier == .free || ownsPro || (trialCredits[model] ?? 0) > 0
    }

    public mutating func addCredit(for model: ModelID) {
        trialCredits[model, default: 0] += 1
    }

    /// Call once a trial generation actually starts. Returns false if there was no credit.
    @discardableResult
    public mutating func consumeCredit(for model: ModelID) -> Bool {
        guard let n = trialCredits[model], n > 0 else { return false }
        trialCredits[model] = n - 1
        return true
    }
}

/// The sample rate of exported files. The Library keeps every recording as it was made.
public enum ExportSampleRate: Int, CaseIterable, Codable, Sendable, Identifiable {
    case khz48 = 48_000
    case khz44 = 44_100
    case khz24 = 24_000

    public var id: Int { rawValue }
    /// What today's voices make, so nothing is lost.
    public static let `default`: ExportSampleRate = .khz48

    public var label: String {
        switch self {
        case .khz48: return "48 kHz"
        case .khz44: return "44.1 kHz"
        case .khz24: return "24 kHz"
        }
    }
}

/// Export choices (spec §6). MP3 is the default because every phone, editor and website takes it.
public enum ExportFormat: String, CaseIterable, Codable, Sendable, Identifiable {
    case mp3
    case aac192
    case alac
    case wav

    public var id: String { rawValue }
    public static let `default`: ExportFormat = .mp3

    public var label: String {
        switch self {
        case .mp3: return "MP3"
        case .aac192: return "AAC"
        case .alac: return "Apple Lossless"
        case .wav: return "WAV"
        }
    }

    public var detail: String {
        switch self {
        case .mp3: return "Works everywhere"
        case .aac192: return "Small files, up to 192 kbps"
        case .alac: return "No quality loss"
        case .wav: return "No quality loss, largest files"
        }
    }

    public var fileExtension: String {
        switch self {
        case .mp3: return "mp3"
        case .aac192, .alac: return "m4a"
        case .wav: return "wav"
        }
    }

    /// AAC bit rate: 192 kbps, capped at the encoder's mono limit (6 bits/sample) for low sample rates.
    /// 24 kHz Kokoro → 144 kbps, still above the 128 kbps floor.
    public static func aacBitRate(sampleRate: Int) -> Int {
        min(192_000, 6 * sampleRate)
    }

    /// MP3 bit rate, constant: 192 kbps at 32 kHz and up (44.1 / 48 kHz models); 160 kbps, the MP3 maximum,
    /// at 24 kHz (Kokoro).
    public static func mp3BitRate(sampleRate: Int) -> Int {
        sampleRate >= 32_000 ? 192_000 : 160_000
    }

    /// Bytes per second of audio, for showing the export size before exporting.
    public func estimatedBytesPerSecond(sampleRate: Int) -> Int {
        switch self {
        case .mp3: return Self.mp3BitRate(sampleRate: sampleRate) / 8
        case .aac192: return Self.aacBitRate(sampleRate: sampleRate) / 8
        case .alac: return sampleRate * 2 * 6 / 10 // 16-bit, ~60% after lossless compression
        case .wav: return sampleRate * 2 // 16-bit mono
        }
    }
}
