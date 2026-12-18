import Foundation

/// App Store screenshots made in CI (scripts/ci_store_shots.sh) launch Debug builds with `-StoreDemo YES`:
/// the simulator has no Apple-hosted asset packs, so Kokoro is shown as installed, and its section is open.
/// `-ShowPro YES` opens the Pro page. Release builds ignore both.
enum StoreDemo {
    #if DEBUG
    static let isOn = UserDefaults.standard.bool(forKey: "StoreDemo")
    static let showsPro = UserDefaults.standard.bool(forKey: "ShowPro")
    #else
    static let isOn = false
    static let showsPro = false
    #endif
}
