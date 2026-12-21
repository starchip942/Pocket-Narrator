import Foundation
import Observation
import TTSCore
#if canImport(GoogleMobileAds)
import AppTrackingTransparency
import GoogleMobileAds
import UserMessagingPlatform
#endif

/// Rewarded ads: watch one ad → 1 free generation (max 500 characters) of one Pro model (spec §7).
/// No other ads anywhere. Consent (UMP, for GDPR) and App Tracking Transparency come first.
@MainActor
@Observable
final class AdsManager {
    private(set) var isReady = false
    private(set) var isLoading = false
    private(set) var isStarted = false
    /// Consent is being asked for: a second tap waits instead of asking twice.
    private var isStarting = false
    var message: String?

    /// True when the ads SDK is in this build.
    /// Google's ad SDK doesn't support iPad apps running on a Mac, so Mac users get the Pro free trial instead.
    static var isAvailable: Bool {
        #if canImport(GoogleMobileAds)
        return !DeviceInfo.isMac
        #else
        return false
        #endif
    }

    #if canImport(GoogleMobileAds)
    private var ad: RewardedAd?
    #endif

    /// Ask for consent (where required), tracking permission, then start the SDK and preload one ad.
    /// Called the first time the user taps "Watch an ad", not at launch.
    func startIfNeeded() async {
        #if canImport(GoogleMobileAds)
        guard Self.isAvailable, !isStarted, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        do {
            try await ConsentInformation.shared.requestConsentInfoUpdate(with: RequestParameters())
            try await ConsentForm.loadAndPresentIfRequired(from: nil)
        } catch {
            // Consent couldn't be gathered (offline?). canRequestAds below decides.
        }
        guard ConsentInformation.shared.canRequestAds else {
            message = "Ads aren't available right now."
            return
        }
        if ATTrackingManager.trackingAuthorizationStatus == .notDetermined {
            _ = await ATTrackingManager.requestTrackingAuthorization()
        }
        _ = await MobileAds.shared.start()
        isStarted = true
        await load()
        #endif
    }

    func load() async {
        #if canImport(GoogleMobileAds)
        // Never before consent: `startIfNeeded` sets isStarted only once ads may be requested.
        guard isStarted, !isLoading, ad == nil else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            ad = try await RewardedAd.load(with: AppConfig.rewardedAdUnitID, request: Request())
            isReady = true
            message = nil
        } catch {
            isReady = false
            message = "No ad is available right now. Try again in a minute."
        }
        #endif
    }

    /// Show the ad; `onReward` runs only if the user watched it to the reward point.
    func show(onReward: @escaping @MainActor () -> Void) {
        #if canImport(GoogleMobileAds)
        guard isStarted else { return } // startIfNeeded has said why
        guard let ad else {
            Task { await load() }
            message = "The ad is still loading. Try again in a few seconds."
            return
        }
        self.ad = nil
        isReady = false
        ad.present(from: nil) {
            Task { @MainActor in onReward() }
        }
        Task { await load() } // preload the next one
        #else
        message = "Ads aren't included in this build."
        #endif
    }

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
