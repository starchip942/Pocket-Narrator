import SwiftUI
import TTSCore

/// The yellow diamond in the top-right corner of every tab. Opens the Pro page.
struct ProDiamondButton: View {
    /// Opens the Pro page right away (App Store screenshots only, see StoreDemo).
    var opensAtLaunch = false
    @Environment(ProStore.self) private var pro
    @State private var showingPro = false

    var body: some View {
        Button { showingPro = true } label: {
            ProGem(size: 22)
        }
        .accessibilityLabel(pro.ownsPro ? "Pro, active" : "Pro")
        .onAppear { if opensAtLaunch { showingPro = true } }
        .sheet(isPresented: $showingPro) {
            NavigationStack { ProView(showsDone: true) }
                .presentationDragIndicator(.visible)
        }
    }
}

/// Pro: what it includes, what runs on this device, and the subscription (free trial, then monthly).
struct ProView: View {
    var showsDone = false

    @Environment(ProStore.self) private var pro
    @Environment(ModelStore.self) private var models
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var managing = false
    @State private var loadingPrices = true

    private static let proModels = ModelID.available.filter { $0.tier == .pro && EngineRegistry.isIncluded($0) }
    private static let deviceName = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"

    /// Counted, so the page never promises voices this version doesn't have or this device can't run.
    private var proVoices: Int {
        Self.proModels.filter { models.runsHere($0) }.reduce(0) { $0 + VoiceCatalog.voices(for: $1).count }
    }

    var body: some View {
        ZStack {
            StarfieldView()
            List {
                header
                if EngineRegistry.isIncluded(.proDefault) { best }
                benefits
                purchase
            }
            .scrollContentBackground(.hidden)
            .defaultScrollAnchor(StoreDemo.memoryBytes == nil ? .top : .bottom) // CI looks at the plans
        }
        .inlineTitle()
        .task { await loadPrices() }
        .manageSubscriptionsSheet(isPresented: $managing)
        .onChange(of: managing) { _, open in
            if !open { Task { await pro.refreshEntitlement() } }
        }
        .toolbar {
            if showsDone {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func loadPrices() async {
        loadingPrices = true
        await pro.loadPricesIfNeeded()
        loadingPrices = false
    }

    // MARK: Sections

    private var header: some View {
        Section {
            VStack(spacing: 10) {
                ProGem(size: 64)
                Text("Pro").font(.largeTitle.bold())
                Text(pro.ownsPro ? "Everything below is unlocked." : pro.hasPrices ? "\(pro.offerSummary). Cancel anytime." : "\(pro.offerSummary).")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .listRowBackground(Color.clear)
        }
    }

    /// The model Pro starts with: hear it here, and get it here once Pro is active.
    private var best: some View {
        let model = ModelID.proDefault
        let variant = models.variantToShow(model)
        return Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(model.displayName).font(.title3.bold())
                    NewBadge()
                }
                Text("The best voice in the app. A woman and a man who sound like real people.")
                    .font(.subheadline).foregroundStyle(Theme.secondaryText)
            }
            .padding(.vertical, 4)
            ForEach(VoiceCatalog.voices(for: model)) { voice in
                HStack {
                    Text(voice.name)
                    Spacer()
                    SampleButton(model: model, voice: voice.id)
                }
            }
            if !models.runsHere(model) {
                Text("It needs more memory than this \(Self.deviceName) has, so you can hear it here but not use it.")
                    .font(.subheadline).foregroundStyle(Theme.warning)
            } else if pro.ownsPro, let variant, !models.isInstalled(variant) { ModelDownload(variant: variant) }
        }
        .skyRow()
    }

    private var benefits: some View {
        Section("What you get") {
            Benefit(icon: "person.wave.2", title: "More natural voices",
                    detail: "\(proVoices) more voices that sound closer to a real person.")
            Benefit(icon: "text.alignleft", title: "No length limit",
                    detail: "Read a whole chapter in one go. Without Pro, a reading over 5,000 characters needs an ad.")
            Benefit(icon: "text.badge.plus", title: "Queue",
                    detail: "Line up texts and they're read one after another into your Library.")
            Benefit(icon: "waveform.badge.mic", title: "Your own voice",
                    detail: models.canUseOwnVoice
                        ? "Record 10 to 30 seconds of someone speaking, with their permission, and it reads in that voice."
                        : "Not on this \(Self.deviceName): it needs more memory.")
            Benefit(icon: "square.and.arrow.down", title: "Import voice models",
                    detail: "Add voices from Hugging Face or from a file on your device.")
            Benefit(icon: "play.slash", title: "No ads",
                    detail: "You never need to watch an ad.")
        }
        .skyRow()
    }

    /// Said right above the prices, before anyone pays: what this device can't run.
    @ViewBuilder private var limits: some View {
        let tooBig = Self.proModels.filter { !models.runsHere($0) }
        if !tooBig.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label("\(Self.names(tooBig)) \(tooBig.count == 1 ? "doesn't" : "don't") run on this \(Self.deviceName)",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.body.weight(.semibold)).foregroundStyle(Theme.warning)
                Text(limitsDetail(tooBig)).font(.subheadline).foregroundStyle(Theme.secondaryText)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
    }

    private func limitsDetail(_ tooBig: [ModelID]) -> String {
        let works = Self.proModels.filter { models.runsHere($0) }
        var text = tooBig.count == 1 ? "It needs more memory than this \(Self.deviceName) has." : "They need more memory than this \(Self.deviceName) has."
        if !models.canUseOwnVoice { text += " Making your own voice doesn't work here either." }
        if !works.isEmpty { text += " \(Self.names(works)) \(works.count == 1 ? "works" : "work"), and so does everything else in Pro." }
        return text
    }

    private static func names(_ models: [ModelID]) -> String {
        models.map(\.displayName).formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
    }

    private var purchase: some View {
        Section {
            limits
            if pro.ownsPro {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Pro is active", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                    if let status = pro.statusLine {
                        Text(status).font(.subheadline).foregroundStyle(Theme.secondaryText)
                    }
                }
                Button("Manage Subscription") {
                    managing = true
                }
            } else if !pro.hasPrices {
                // No made-up prices: what's shown here must be what the App Store charges.
                if loadingPrices {
                    HStack(spacing: 10) { ProgressView(); Text("Getting prices from the App Store…").foregroundStyle(Theme.secondaryText) }
                } else {
                    Text("Couldn't reach the App Store. Check your connection and try again.").foregroundStyle(Theme.secondaryText)
                    Button("Try Again") { Task { await loadPrices() } }
                }
            } else {
                ForEach(pro.plans) { plan in
                    planRow(plan)
                }
                Button(pro.buttonTitle) { Task { await pro.purchase() } }
                    .buttonStyle(.primary)
                    .disabled(pro.isPurchasing)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
            if pro.canTestUnlock {
                Button(pro.testUnlock ? "Lock Pro Again (Test)" : "Unlock Pro (Test)") { pro.testUnlock.toggle() }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 10) {
                if let message = pro.message { Text(message) }
                if !pro.ownsPro {
                    if pro.hasPrices { Text(pro.terms) }
                    Button("Restore Purchases") { Task { await pro.restore() } }
                }
                HStack(spacing: 16) {
                    Button("Terms of Use") { openURL(AppConfig.termsOfUseURL) }
                    Button("Privacy Policy") { openURL(AppConfig.privacyPolicyURL) }
                }
            }
            .font(.footnote)
            .padding(.top, 4)
        }
    }

    /// One plan choice: name, price, and for yearly the price per month.
    private func planRow(_ plan: ProStore.Plan) -> some View {
        let selected = pro.plan == plan
        return Button {
            pro.plan = plan
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.name).foregroundStyle(Theme.primaryText)
                    if plan == .yearly, let perMonth = pro.yearlyPerMonth {
                        Text("Works out to \(perMonth)").font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                }
                Spacer()
                Text(pro.pricePerPeriod(for: plan)).monospacedDigit().foregroundStyle(Theme.secondaryText)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Theme.accent : Theme.secondaryText)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// One row on the Pro page: a gold symbol, a title and one plain sentence.
private struct Benefit: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.body.weight(.medium))
                .foregroundStyle(Theme.gold)
                .frame(width: 26, alignment: .center)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold))
                Text(detail).font(.subheadline).foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
