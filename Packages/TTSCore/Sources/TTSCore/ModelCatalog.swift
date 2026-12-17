/// The three Phase 1 models, their precisions, sizes and where the files come from.
/// Sizes are the real download sizes where known; update them from the hosted manifest once models are converted.

public enum ModelID: String, CaseIterable, Codable, Sendable, Identifiable {
    case kokoro
    case zonos3Mini
    case voxcpm2

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .kokoro: return "Kokoro"
        case .zonos3Mini: return "ZONOS3-Mini"
        case .voxcpm2: return "VoxCPM2"
        }
    }

    public var tier: Tier {
        self == .kokoro ? .free : .pro
    }

    /// Native output sample rate. Never downsample (spec §6).
    public var sampleRate: Int {
        switch self {
        case .kokoro: return 24_000
        case .zonos3Mini: return 44_100
        case .voxcpm2: return 48_000
        }
    }

    /// "24 kHz", "44.1 kHz", "48 kHz".
    public var sampleRateLabel: String {
        let tenths = sampleRate / 100
        return tenths % 10 == 0 ? "\(tenths / 10) kHz" : "\(tenths / 10).\(tenths % 10) kHz"
    }

    public var license: String { "Apache-2.0" }

    public var tagline: String {
        switch self {
        case .kokoro: return "Quick and clear. Free. 54 voices."
        case .zonos3Mini: return "Fuller and more expressive. 25 voices."
        case .voxcpm2: return "The most lifelike. 8 voices."
        }
    }
}

public enum Tier: String, Codable, Sendable {
    case free
    case pro
}

/// What the user picks in Settings. Spec §3: FP16 is the default; "FP8" is 8-bit weight quantization
/// because Apple hardware has no true FP8 compute.
public enum Precision: String, CaseIterable, Codable, Sendable, Identifiable {
    case fp32
    case fp16
    case int8

    public var id: String { rawValue }

    public static let `default`: Precision = .fp16

    public var label: String {
        switch self {
        case .fp32: return "FP32 (Highest Quality)"
        case .fp16: return "FP16 (High Quality)"
        case .int8: return "FP8 (Compact)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .fp32: return "FP32 (Highest Quality)"
        case .fp16: return "FP16 (High Quality)"
        case .int8: return "FP8 (Compact)"
        }
    }

    public var explanation: String {
        switch self {
        case .fp32: return "Biggest download. Most people can't hear a difference from FP16."
        case .fp16: return "Recommended."
        case .int8: return "Smallest download. Very slightly lower quality."
        }
    }
}

/// Where a variant's files come from.
public enum VariantSource: Equatable, Codable, Sendable {
    /// Shipped inside the app (works at first launch, App Review 4.2.3).
    case bundled(folderName: String)
    /// Downloaded on request from a Hugging Face repo (later: our own host / Apple-hosted asset packs).
    case huggingFace(repo: String)
    /// Not converted for iOS yet. Shown in the picker but can't be chosen.
    case notYetAvailable
}

public struct ModelVariant: Equatable, Codable, Sendable, Identifiable {
    public let model: ModelID
    public let precision: Precision
    /// Bytes to download (or bundled size).
    public let downloadBytes: Int64
    /// Rough peak RAM while generating.
    public let ramBytes: Int64
    public let source: VariantSource

    public var id: String { "\(model.rawValue)-\(precision.rawValue)" }

    public init(model: ModelID, precision: Precision, downloadBytes: Int64, ramBytes: Int64, source: VariantSource) {
        self.model = model
        self.precision = precision
        self.downloadBytes = downloadBytes
        self.ramBytes = ramBytes
        self.source = source
    }

    public var isBundled: Bool {
        if case .bundled = source { return true }
        return false
    }

    public var isAvailable: Bool { source != .notYetAvailable }
}

public enum ModelCatalog {
    static let mb: Int64 = 1_000_000
    static let gb: Int64 = 1_000_000_000

    /// Kokoro is the full v1.0 model as ONNX (sherpa-onnx's export, csukuangfj/kokoro-multi-lang-v1_0), run on the CPU.
    /// FP32, the original file, is bundled (~360 MB with voices and the word guesser) and is the default on every device;
    /// 8-bit is sherpa-onnx's quantized copy (~150 MB download). Kokoro has no FP16 version.
    /// The precision a model starts at: Kokoro runs its full FP32 model everywhere; the others start at FP16.
    public static func defaultPrecision(for model: ModelID) -> Precision {
        model == .kokoro ? .fp32 : .default
    }

    public static let all: [ModelVariant] = [
        ModelVariant(model: .kokoro, precision: .fp32, downloadBytes: 362 * mb, ramBytes: 900 * mb, source: .bundled(folderName: "Kokoro-FP32")),
        ModelVariant(model: .kokoro, precision: .int8, downloadBytes: 150 * mb, ramBytes: 500 * mb, source: .huggingFace(repo: "csukuangfj/kokoro-int8-multi-lang-v1_0")),

        ModelVariant(model: .zonos3Mini, precision: .fp32, downloadBytes: 3_200 * mb, ramBytes: 4_000 * mb, source: .notYetAvailable),
        ModelVariant(model: .zonos3Mini, precision: .fp16, downloadBytes: 1_600 * mb, ramBytes: 2_200 * mb, source: .notYetAvailable),
        // Our 8-bit build (no 4-bit): Zyphra's release weights exported as Q8_0 and repacked for the Swift-MLX port.
        // Hosted at HydroLabs/ZONOS3-Mini-swift-q8. RAM is an estimate until measured on device (docs/PRO-MODELS.md).
        ModelVariant(model: .zonos3Mini, precision: .int8, downloadBytes: 1_660 * mb, ramBytes: 3_000 * mb,
                     source: .huggingFace(repo: "HydroLabs/ZONOS3-Mini-swift-q8")),

        // VoxCPM2 on MLX (soniqo/speech-swift). No FP32 (spec §3). RAM is measured-in-spirit estimates: the 8-bit
        // build keeps non-quantized layers in FP32 at runtime (~3.6 GB), plus working memory. The 55% budget in
        // DeviceCapability makes 8-bit need an 8 GB device and FP16 a 12 GB one (or a Mac).
        ModelVariant(model: .voxcpm2, precision: .fp16, downloadBytes: 4_960 * mb, ramBytes: 6_200 * mb,
                     source: .huggingFace(repo: "aufklarer/VoxCPM2-MLX-bf16")),
        ModelVariant(model: .voxcpm2, precision: .int8, downloadBytes: 2_955 * mb, ramBytes: 4_300 * mb,
                     source: .huggingFace(repo: "aufklarer/VoxCPM2-MLX-int8")),
    ]

    public static func variants(for model: ModelID) -> [ModelVariant] {
        all.filter { $0.model == model }
    }

    public static func variant(_ model: ModelID, _ precision: Precision) -> ModelVariant? {
        all.first { $0.model == model && $0.precision == precision }
    }

    public static func supportedPrecisions(for model: ModelID) -> [Precision] {
        variants(for: model).map(\.precision)
    }
}
