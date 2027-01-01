import Foundation
import Observation
import StoreKit

/// Pro is an auto-renewable subscription, monthly ($4.99) or yearly ($29.99), both in one subscription group and
/// both free for 7 days for new subscribers (Apple's introductory offer). It unlocks the Pro models, imports and your own voices while it's active (spec §7).
/// Access comes only from StoreKit's verified current entitlements, checked on launch, on every transaction
/// update and before every Pro model load. A lapsed, cancelled-and-expired or refunded subscription drops out
/// automatically. Downloaded models stay on the device but lock again.
@MainActor
@Observable
final class ProStore {
    enum Plan: String, CaseIterable, Identifiable {
        case monthly, yearly
        var id: String { rawValue }
        var productID: String { self == .monthly ? AppConfig.proProductID : AppConfig.proYearlyProductID }
        var name: String { self == .monthly ? "Monthly" : "Yearly" }
    }

    private(set) var products: [Plan: Product] = [:]
    /// The plan picked on the Pro page.
    var plan: Plan = .monthly
    /// The selected plan's product, once the App Store has answered.
    var product: Product? { products[plan] }
    /// True while the subscription (or its free trial) is active.
    private(set) var ownsPro = StoreDemo.unlocksPro
    /// True if this Apple Account can still get the free trial. Assumed until the App Store says otherwise.
    private(set) var trialEligible = true
    /// For subscribers: "Free trial until 21 Dec 2026, then $4.99 a month." / "Renews on 14 Jan 2027." …
    private(set) var statusLine: String?
    private(set) var isPurchasing = false
    var message: String?

    private var updates: Task<Void, Never>?

    /// Whether this copy may unlock Pro without a purchase: test copies, and TestFlight builds made with the switch.
    /// Never a copy from the App Store, whatever was compiled in.
    private(set) var canTestUnlock = AppConfig.isTestBuild
    var testUnlock: Bool = (AppConfig.isTestBuild || AppConfig.hasTestUnlock) && UserDefaults.standard.bool(forKey: "testUnlockPro") {
        didSet {
            UserDefaults.standard.set(testUnlock, forKey: "testUnlockPro")
            Task { await refreshEntitlement() }
        }
    }

    init() {
        updates = Task { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let transaction) = update { await transaction.finish() }
                await self?.refreshEntitlement()
            }
        }
        Task { [weak self] in
            // What's owned first: it needs no network, and a subscriber shouldn't wait for the prices.
            await self?.refreshEntitlement()
            await self?.loadProduct()
            await self?.refreshEntitlement() // the status line uses the prices
        }
    }

    /// The plans that can be bought. One whose price didn't load is left out, so the other can still be bought.
    var plans: [Plan] { Plan.allCases.filter { products[$0] != nil || StoreDemo.isOn } }

    /// The App Store has answered, so the prices and the trial on screen are real.
    var hasPrices: Bool { !plans.isEmpty }

    /// Called when the Pro page opens: tries again if the app started offline.
    func loadPricesIfNeeded() async {
        guard plans.count < Plan.allCases.count else { return }
        await loadProduct()
        await refreshEntitlement()
    }

    // MARK: Wording (all built from the App Store's own data, with fallbacks until it loads)

    /// Localized price from the App Store ("$4.99", "₺189,99"…).
    var displayPrice: String { displayPrice(for: plan) }

    func displayPrice(for plan: Plan) -> String {
        products[plan]?.displayPrice ?? (plan == .monthly ? AppConfig.proPriceFallback : AppConfig.proYearlyPriceFallback)
    }

    /// "$4.99 a month" / "$29.99 a year" for the selected plan.
    var pricePerPeriod: String { pricePerPeriod(for: plan) }

    func pricePerPeriod(for plan: Plan) -> String {
        guard let period = products[plan]?.subscription?.subscriptionPeriod else {
            return "\(displayPrice(for: plan)) \(plan == .monthly ? "a month" : "a year")"
        }
        return "\(displayPrice(for: plan)) \(Self.perPeriod(period))"
    }

    /// The yearly plan worked out per month ("$2.50 a month"), or nil until the App Store answers.
    var yearlyPerMonth: String? {
        guard let yearly = products[.yearly] else { return nil }
        return (yearly.price / 12).formatted(yearly.priceFormatStyle) + " a month"
    }

    /// "7 days".
    var trialLength: String {
        guard let offer = product?.subscription?.introductoryOffer, offer.paymentMode == .freeTrial else {
            return AppConfig.proTrialFallback
        }
        return Self.length(offer.period)
    }

    /// Whether the free trial is offered right now (eligible, and the App Store has a free-trial offer).
    var offersTrial: Bool {
        guard trialEligible else { return false }
        guard let subscription = product?.subscription else { return true }
        return subscription.introductoryOffer?.paymentMode == .freeTrial
    }

    /// "Free for 7 days, then $4.99 a month" or "$4.99 a month".
    var offerSummary: String {
        guard hasPrices else { return "Prices load when you're online" }
        return offersTrial ? "Free for \(trialLength), then \(pricePerPeriod)" : pricePerPeriod
    }

    /// The purchase button on the Pro page.
    var buttonTitle: String {
        offersTrial ? "Start Free Trial" : "Subscribe for \(pricePerPeriod)"
    }

    /// Buttons elsewhere that open the Pro page.
    var seeProTitle: String {
        hasPrices && offersTrial ? "Try Pro Free for \(trialLength.capitalized)" : "See Pro"
    }

    /// Apple requires the price, length and renewal terms next to the purchase button (guideline 3.1.2).
    var terms: String {
        let renewal = "Pro renews automatically at \(pricePerPeriod) until you cancel. Cancel at least 24 hours before the end of the current period to avoid being charged for the next one. Payment is charged to your Apple Account. Manage or cancel in Settings > your name > Subscriptions."
        return offersTrial
            ? "The first \(trialLength) are free. If you don't cancel during the trial, you'll be charged \(displayPrice) when it ends. " + renewal
            : renewal
    }

    // MARK: StoreKit

    func loadProduct() async {
        do {
            let loaded = try await Product.products(for: Plan.allCases.map(\.productID))
            for plan in Plan.allCases {
                if let found = loaded.first(where: { $0.id == plan.productID }) { products[plan] = found }
            }
            if products[plan] == nil, let other = plans.first { plan = other }
        } catch {
            // Keep what's there: a failed second try doesn't take the prices away.
        }
        // Both plans share one subscription group, so eligibility is the same for either.
        if let subscription = products.values.first?.subscription {
            trialEligible = await subscription.isEligibleForIntroOffer
        }
    }

    func refreshEntitlement() async {
        var active: Transaction?
        // currentEntitlements already leaves out expired subscriptions, and keeps ones in a billing grace period
        // (payment failed, Apple is retrying): checking the expiry date here would lock Pro during the grace period.
        var newestSigned = SecureStore.date(for: Self.newestSignedKey) ?? .distantPast
        for await result in Transaction.currentEntitlements {
            if case .verified(let t) = result, Self.productIDs.contains(t.productID), t.revocationDate == nil {
                active = t
                newestSigned = max(newestSigned, t.signedDate)
            }
        }
        SecureStore.set(newestSigned, for: Self.newestSignedKey)
        if let t = active, await Self.ranOutBeforeTrustedNow(t, trustedNow: max(Date(), newestSigned)) {
            active = nil
        }
        if AppConfig.hasTestUnlock, !canTestUnlock, case .verified(let app)? = try? await AppTransaction.shared {
            canTestUnlock = app.environment != .production
        }
        ownsPro = active != nil || (canTestUnlock && testUnlock) || StoreDemo.unlocksPro
        await refreshStatus(active)
    }

    private func refreshStatus(_ transaction: Transaction?) async {
        guard let transaction, let expires = transaction.expirationDate else {
            statusLine = (canTestUnlock && testUnlock) ? "Unlocked for testing." : nil
            return
        }
        var willRenew = true
        let activePlan = Plan.allCases.first { $0.productID == transaction.productID } ?? .monthly
        if let statuses = try? await products[activePlan]?.subscription?.status {
            for status in statuses {
                if case .verified(let info) = status.renewalInfo, Self.productIDs.contains(info.currentProductID) {
                    willRenew = info.willAutoRenew
                }
            }
        }
        let date = expires.formatted(date: .abbreviated, time: .omitted)
        if expires < Date() {
            statusLine = "There's a problem with your payment. Update it in Settings > your name > Subscriptions to keep Pro."
            trialEligible = false
            return
        }
        let inTrial = transaction.offer?.type == .introductory && transaction.offer?.paymentMode == .freeTrial
        if inTrial {
            statusLine = willRenew ? "Free trial until \(date), then \(pricePerPeriod(for: activePlan))."
                                   : "Free trial until \(date). It won't renew."
        } else {
            statusLine = willRenew ? "Renews on \(date)." : "Ends on \(date). It won't renew."
        }
        trialEligible = false
    }

    func purchase() async {
        if product == nil { await loadProduct() }
        guard let product = self.product else {
            message = "Couldn't reach the App Store. Check your connection and try again."
            return
        }
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                if case .verified(let transaction) = verification {
                    await transaction.finish()
                    await refreshEntitlement()
                    message = "Pro is ready to use."
                } else {
                    message = "The purchase couldn't be verified. Try Restore Purchases."
                }
            case .pending:
                message = "Your purchase is waiting for approval, for example by a parent."
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            message = "Purchase failed: \(error.localizedDescription)"
        }
    }

    /// Required by Apple: brings back an active subscription on a new device or after reinstalling.
    func restore() async {
        do {
            try await AppStore.sync()
            await loadProduct()
            await refreshEntitlement()
            message = ownsPro ? "Pro restored." : "No active Pro subscription was found for this Apple Account."
        } catch StoreKitError.userCancelled {
            // They closed the sign-in: nothing to say.
        } catch {
            message = "Restore failed: \(error.localizedDescription)"
        }
    }

    private static let productIDs = Set(Plan.allCases.map(\.productID))

    /// Pro works offline, so StoreKit judges expiry by the device clock, and setting the clock back could keep an
    /// expired subscription going. Apple signs every transaction with its own time (signedDate), so the newest one
    /// seen is a moment that has certainly passed. A subscription that ended before it, and isn't in Apple's
    /// billing grace period, stays locked whatever the clock says. A clock set forward by mistake changes nothing.
    private static let newestSignedKey = "newestSignedDate"

    private static func ranOutBeforeTrustedNow(_ t: Transaction, trustedNow: Date) async -> Bool {
        guard let expires = t.expirationDate, expires < trustedNow else { return false }
        guard let status = await t.subscriptionStatus else { return false } // don't lock when it can't be looked up
        if status.state == .inGracePeriod { return false }
        if case .verified(let info) = status.renewalInfo, let grace = info.gracePeriodExpirationDate,
           grace > trustedNow {
            return false
        }
        return true
    }

    // MARK: Formatting

    private static func perPeriod(_ period: Product.SubscriptionPeriod) -> String {
        if period.value == 1 {
            switch period.unit {
            case .day: return "a day"
            case .week: return "a week"
            case .month: return "a month"
            case .year: return "a year"
            @unknown default: return "a month"
            }
        }
        return "every \(length(period))"
    }

    private static func length(_ period: Product.SubscriptionPeriod) -> String {
        let n = period.value
        switch period.unit {
        case .day: return n == 1 ? "1 day" : "\(n) days"
        case .week: return n == 1 ? "7 days" : "\(n * 7) days"
        case .month: return n == 1 ? "1 month" : "\(n) months"
        case .year: return n == 1 ? "1 year" : "\(n) years"
        @unknown default: return "\(n)"
        }
    }
}
