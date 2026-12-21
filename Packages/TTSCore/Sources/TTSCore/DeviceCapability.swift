/// Decides what a device can run (spec §4). The app fills in the numbers from
/// `os_proc_available_memory()`, `ProcessInfo.physicalMemory` and the free disk space.
public struct DeviceCapability: Equatable, Sendable {
    /// Total RAM of the device (e.g. 4 GB on iPhone 11).
    public var physicalMemoryBytes: Int64
    /// Memory this app can still use right now.
    public var availableMemoryBytes: Int64
    /// Free storage.
    public var freeDiskBytes: Int64

    public init(physicalMemoryBytes: Int64, availableMemoryBytes: Int64, freeDiskBytes: Int64) {
        self.physicalMemoryBytes = physicalMemoryBytes
        self.availableMemoryBytes = availableMemoryBytes
        self.freeDiskBytes = freeDiskBytes
    }

    public enum Verdict: Equatable, Sendable {
        case ok
        case notYetAvailable
        case needsMoreMemory(neededBytes: Int64)
        case needsMoreStorage(neededBytes: Int64)

        public var isOK: Bool { self == .ok }

        /// Short reason shown under a greyed-out option.
        public var reason: String? {
            switch self {
            case .ok: return nil
            case .notYetAvailable: return "Coming soon"
            case .needsMoreMemory: return "Needs more memory than this device has"
            case .needsMoreStorage(let bytes): return "Needs \(SizeFormatter.string(fromBytes: bytes)) of free space"
            }
        }
    }

    /// How a model's memory need compares with this device's total memory (shown as a badge next to the model).
    public enum MemoryFit: Equatable, Sendable {
        /// Fits easily. No badge.
        case comfortable
        /// Runs, but close to the limit: iOS may close it if other apps are using memory (yellow).
        case tight
        /// Won't load on this device. Can't be downloaded or used (red).
        case tooLarge
    }

    /// Above this share of total memory a model won't load (red).
    public static let maxMemoryPercent: Int64 = 60
    /// From this share up to the maximum it's a tight fit (yellow).
    public static let tightMemoryPercent: Int64 = 40

    /// Judged by total memory (stable), so the badge doesn't flicker as other apps come and go.
    public func memoryFit(for variant: ModelVariant) -> MemoryFit {
        if variant.ramBytes > physicalMemoryBytes * Self.maxMemoryPercent / 100 { return .tooLarge }
        if variant.ramBytes > physicalMemoryBytes * Self.tightMemoryPercent / 100 { return .tight }
        return .comfortable
    }

    /// Keep this share of free space untouched so iOS doesn't run out of room.
    public static let storageSafetyMarginBytes: Int64 = 500_000_000

    /// Can this device run (and, if needed, download) the variant?
    /// `alreadyInstalled`: skip the storage check (bundled or downloaded already).
    public func verdict(for variant: ModelVariant, alreadyInstalled: Bool) -> Verdict {
        guard variant.isAvailable else { return .notYetAvailable }
        // An app can use only part of the device's memory. Red ("too large") models are blocked outright.
        if memoryFit(for: variant) == .tooLarge {
            return .needsMoreMemory(neededBytes: variant.ramBytes)
        }
        if !alreadyInstalled && !variant.isBundled {
            let needed = variant.downloadBytes + Self.storageSafetyMarginBytes
            if needed > freeDiskBytes {
                return .needsMoreStorage(neededBytes: variant.downloadBytes)
            }
        }
        return .ok
    }

    /// Right before loading: could the weights alone fit in what's free at this moment? If not, iOS would close the app.
    /// Only sure failures count (`ramBytes` is an estimate), and 0 means the system couldn't say (the simulator).
    public func hasMemoryToLoadNow(_ variant: ModelVariant) -> Bool {
        availableMemoryBytes <= 0 || availableMemoryBytes >= variant.downloadBytes
    }

    /// The precision to use: the user's choice if it runs here, otherwise the best one that does.
    public func effectivePrecision(for model: ModelID, preferred: Precision, installed: Set<String>) -> Precision? {
        let order: [Precision]
        switch preferred {
        case .fp32: order = [.fp32, .fp16, .int8]
        case .fp16: order = [.fp16, .int8, .fp32]
        case .int8: order = [.int8, .fp16, .fp32]
        }
        for precision in order {
            guard let variant = ModelCatalog.variant(model, precision) else { continue }
            let isInstalled = variant.isBundled || installed.contains(variant.id)
            if isInstalled && verdict(for: variant, alreadyInstalled: true).isOK {
                return precision
            }
        }
        return nil
    }
}
