import TTSCore

extension ModelID {
    /// The models compiled into this build, in catalog order. Every list in the app uses this, so a model that
    /// isn't in this version (ZONOS3-Mini right now) doesn't show up anywhere.
    static var available: [ModelID] { allCases.filter(EngineRegistry.isIncluded) }

    /// "ZONOS3-Mini and VoxCPM2", or just "VoxCPM2", for text about Pro.
    static var proModelNames: String {
        available.filter { $0.tier == .pro }.map(\.displayName).joined(separator: " and ")
    }
}
