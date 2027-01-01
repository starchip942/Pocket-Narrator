import Foundation

/// App Store screenshots made in CI (scripts/ci_store_shots.sh) launch Debug builds with `-StoreDemo YES`:
/// prices are shown without the App Store, and Kokoro's section is open. `-ShowPro YES` opens the Pro page.
/// `-ReadAtLaunch "text"` reads the text once the app is open (scripts/ci_simulator.sh checks that Kokoro works
/// without any download). `-UnlockPro YES` opens Pro, so CI can read with a Pro voice too, and
/// `-DownloadAtLaunch YES` downloads the chosen voice first. `-ShowFeedback YES` opens the bug report form, and
/// `-SendFeedback "text"` sends from it (as a test message, which the server doesn't keep). `-ShowCrashReport YES`
/// asks about a made-up crash. `-MemoryGB 6` shows the app as on a device with that much memory. Release builds ignore all of them.
enum StoreDemo {
    #if DEBUG
    static let isOn = UserDefaults.standard.bool(forKey: "StoreDemo")
    static let showsPro = UserDefaults.standard.bool(forKey: "ShowPro")
    static let unlocksPro = UserDefaults.standard.bool(forKey: "UnlockPro")
    static let downloadsVoice = UserDefaults.standard.bool(forKey: "DownloadAtLaunch")
    static let textToRead = UserDefaults.standard.string(forKey: "ReadAtLaunch")
    static let showsFeedback = UserDefaults.standard.bool(forKey: "ShowFeedback")
    static let showsCrashReport = UserDefaults.standard.bool(forKey: "ShowCrashReport")
    static let feedbackToSend = UserDefaults.standard.string(forKey: "SendFeedback")
    static let memoryBytes: Int64? = { let gb = UserDefaults.standard.integer(forKey: "MemoryGB"); return gb > 0 ? Int64(gb) * 1_000_000_000 : nil }()
    #else
    static let isOn = false
    static let showsPro = false
    static let unlocksPro = false
    static let downloadsVoice = false
    static let textToRead: String? = nil
    static let showsFeedback = false
    static let showsCrashReport = false
    static let feedbackToSend: String? = nil
    static let memoryBytes: Int64? = nil
    #endif
}
