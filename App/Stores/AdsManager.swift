import Foundation
import Observation
import TTSCore
#if canImport(GoogleMobileAds)
import AppTrackingTransparency
import GoogleMobileAds
import UserMessagingPlatform
#endif

/// Rewarded ads, always the person's choice: one ad gives one try of a Pro model (up to 500 characters, spec §7), or
/// one reading of a text over the free limit. No other ads anywhere. Consent (UMP, for GDPR) and App Tracking
/// Transparency come first.
@MainActor
@Observable
final class AdsManager {
    /// From the tap until the ad is on screen (or couldn't be): the button waits instead of asking twice.
    private(set) var isPreparing = false
    private var isLoading = false
    private var isStarted = false
    /// Why there was no ad, or no reward.
    var message: String?
    /// The model an ad was asked for in Voices, so `message` shows only there.
    var askedFor: ModelID?

    /// True when the ads SDK is in this build.
    static var isAvailable: Bool {
        #if canImport(GoogleMobileAds)
        return true
        #else
        return false
        #endif
    }

    #if canImport(GoogleMobileAds)
    private var ad: RewardedAd?
    private var loadedAt = Date.distantPast
    /// The last try reached Google, which had no ad. False when it failed for lack of a connection.
    private var googleHadNoAd = false
    /// The SDK holds its delegate weakly.
    private var events: AdEvents?
    #endif

    /// Shows an ad. `onEarned` runs the moment it has been watched far enough, `onClosed` after that, once the ad is off
    /// the screen. Neither runs if there was no ad or it was closed early; `message` then says so.
    /// `onNoAd` runs instead of a message when Google answered but had no ad, as for an app it hasn't reviewed yet. Not
    /// without a connection: then there's always a message, or going offline would be a way around the ad.
    /// `isWanted` is asked just before the ad appears: loading can take a while, and the person may have moved on.
    func watch(isWanted: @escaping @MainActor () -> Bool = { true }, onEarned: @escaping @MainActor () -> Void,
               onClosed: @escaping @MainActor () -> Void = {}, onNoAd: (@MainActor () -> Void)? = nil) async {
        #if canImport(GoogleMobileAds)
        guard !isPreparing else { return }
        isPreparing = true
        defer { isPreparing = false }
        message = nil
        await startIfNeeded()
        guard isStarted else {
            message = "Ads aren't available right now. Check your connection and try again."
            return
        }
        while isLoading { try? await Task.sleep(for: .milliseconds(200)) } // the next ad is already on its way
        if Date().timeIntervalSince(loadedAt) > 55 * 60 { ad = nil } // Google's ads expire after an hour
        await load()
        guard isWanted() else { return }
        guard let ad else {
            if !googleHadNoAd {
                message = "The ad couldn't load. Check your connection and try again."
            } else if let onNoAd {
                onNoAd()
            } else {
                message = "Google has no ad to show right now. Try again later."
            }
            return
        }
        self.ad = nil
        let events = AdEvents { [weak self] outcome in
            self?.events = nil
            switch outcome {
            case .earned: onClosed()
            case .closedEarly: self?.message = "The ad was closed before it finished. Watch it to the end to continue."
            case .failed: self?.message = "The ad couldn't be shown. Try again in a minute."
            }
        }
        self.events = events
        ad.fullScreenContentDelegate = events
        ad.present(from: nil) {
            MainActor.assumeIsolated { // the SDK calls this on the main thread
                events.earned = true
                onEarned()
            }
        }
        Task { await load() } // the next one
        #else
        message = "Ads aren't included in this build."
        #endif
    }

    #if canImport(GoogleMobileAds)
    /// Ask for consent (where required), tracking permission, then start the SDK.
    /// Called the first time the user taps "Watch an ad", not at launch.
    private func startIfNeeded() async {
        guard !isStarted else { return }
        do {
            try await ConsentInformation.shared.requestConsentInfoUpdate(with: RequestParameters())
            try await ConsentForm.loadAndPresentIfRequired(from: nil)
        } catch {
            // Consent couldn't be gathered (offline?). canRequestAds below decides.
        }
        guard ConsentInformation.shared.canRequestAds else { return }
        if ATTrackingManager.trackingAuthorizationStatus == .notDetermined {
            _ = await ATTrackingManager.requestTrackingAuthorization()
        }
        _ = await MobileAds.shared.start()
        isStarted = true
    }

    private func load() async {
        // Never before consent: `startIfNeeded` sets isStarted only once ads may be requested.
        guard isStarted, !isLoading, ad == nil else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            ad = try await RewardedAd.load(with: AppConfig.rewardedAdUnitID, request: Request())
            loadedAt = Date()
        } catch {
            let error = error as NSError
            // GADErrorCode: 2 is a network error, 5 a timeout. The rest are Google's own answers, "no fill" above all.
            googleHadNoAd = error.domain == "com.google.admob" && ![2, 5].contains(error.code)
            print("Ad not loaded: \(error.domain) \(error.code) \(error.localizedDescription)")
        }
    }
    #endif

    /// GDPR "privacy options" entry point (shown in Settings only when required).
    var privacyOptionsRequired: Bool {
        #if canImport(GoogleMobileAds)
        return ConsentInformation.shared.privacyOptionsRequirementStatus == .required
        #else
        return false
        #endif
    }

    func presentPrivacyOptions() async {
        #if canImport(GoogleMobileAds)
        try? await ConsentForm.presentPrivacyOptionsForm(from: nil)
        #endif
    }
}

#if canImport(GoogleMobileAds)
/// What happened to one ad. The SDK calls these on the main thread.
private final class AdEvents: NSObject, FullScreenContentDelegate {
    enum Outcome { case earned, closedEarly, failed }

    var earned = false
    private let onEnd: @MainActor (Outcome) -> Void

    init(onEnd: @escaping @MainActor (Outcome) -> Void) { self.onEnd = onEnd }

    func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
        MainActor.assumeIsolated { onEnd(earned ? .earned : .closedEarly) }
    }

    func ad(_ ad: FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) {
        MainActor.assumeIsolated { onEnd(.failed) }
    }
}
#endif
