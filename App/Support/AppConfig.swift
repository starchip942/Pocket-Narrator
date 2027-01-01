import Foundation

/// Everything the owner must fill in before release lives here (see docs/SETUP-GUIDE.md).
enum AppConfig {
    /// App Store Connect → Subscriptions → the "Pro" group → the monthly subscription's Product ID.
    /// Must match Products.storekit (local testing) and App Store Connect.
    static let proProductID = "com.metesahin.pocketnarrator.pro.monthly"
    /// The yearly plan, in the same subscription group.
    static let proYearlyProductID = "com.metesahin.pocketnarrator.pro.yearly"

    /// AdMob rewarded ad unit ("Pro try"). Builds for testing show Google's public test ads instead: watching or
    /// tapping your own real ads can get an AdMob account closed. Only the build made with the Pro test switch off is real.
    #if DEBUG || TEST_UNLOCK
    static let rewardedAdUnitID = "ca-app-pub-3940256099942544/1712485313"
    #else
    static let rewardedAdUnitID = "ca-app-pub-1761251180542884/2728134756"
    #endif

    /// Hosted privacy policy (docs/privacy-policy.md, published on the Hugging Face Space HydroLabs/pocket-narrator).
    static let privacyPolicyURL = URL(string: "https://hydrolabs-pocket-narrator.static.hf.space/privacy.html")!

    /// Takes bug reports and suggestions from Settings: the Cloudflare Worker in server/feedback. Has no key in it;
    /// the server limits how much one sender can send.
    static let feedbackURL = URL(string: "https://pocket-narrator-feedback.metesahin10.workers.dev/v1/feedback")!

    /// Terms of Use shown next to the subscription button (Apple requires a link). Apple's standard licence
    /// agreement, unless you upload your own in App Store Connect.
    static let termsOfUseURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    /// English word-to-sound list that imported Piper voices read with. sherpa-onnx publishes it; the app
    /// downloads it once, with the first Piper import (6 MB). See docs/IMPORTING.md about its licence.
    static let piperLexiconURL = URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/lexicon-en-us.txt")!

    /// Test copies only (the Swift Playgrounds copy made by scripts/make_playgrounds.py sets this to true).
    /// Shows a "Testing" section in Settings with a switch that unlocks Pro without buying it. Must stay false
    /// in App Store builds.
    static let isTestBuild = false

    /// The same switch in a TestFlight build: the TestFlight workflow's "Pro test switch" box compiles it in
    /// (TEST_UNLOCK). It never works in a copy from the App Store (ProStore.canTestUnlock), but App Review would see
    /// it, so the build you submit must be made with the box off.
    #if TEST_UNLOCK
    static let hasTestUnlock = true
    #else
    static let hasTestUnlock = false
    #endif

    /// Shown until the App Store returns the localized price.
    static let proPriceFallback = "$4.99"
    static let proYearlyPriceFallback = "$29.99"
    /// Shown until the App Store returns the free-trial offer.
    static let proTrialFallback = "7 days"

    /// The name on the Home Screen (CFBundleDisplayName in project.yml), used in on-screen text.
    static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Pocket Narrator"
    }
}
