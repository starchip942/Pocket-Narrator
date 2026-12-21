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
                .macSheetSize(width: 520, height: 680)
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
    @State private var hearingVoices = false

    /// Counted, so the page never promises voices this version doesn't have.
    private static var proVoices: Int {
        ModelID.available.filter { $0.tier == .pro }.reduce(0) { $0 + VoiceCatalog.speakerCount(for: $1) }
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
        }
        .inlineTitle()
        .task { await loadPrices() }
        .sheet(isPresented: $hearingVoices) {
            VoicePickerSheet(browsing: .proDefault)
                .presentationDetents([.medium, .large])
                .macSheetSize()
                .presentationDragIndicator(.visible)
        }
        #if os(iOS)
        .manageSubscriptionsSheet(isPresented: $managing)
        .onChange(of: managing) { _, open in
            if !open { Task { await pro.refreshEntitlement() } }
        }
        #endif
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
                Text("The best voice in the app. A woman and a man who sound like real people, each in six tones, from calm and thoughtful to excited.")
                    .font(.subheadline).foregroundStyle(Theme.secondaryText)
            }
            .padding(.vertical, 4)
            ForEach(CaramelVoice.Speaker.allCases, id: \.self) { speaker in
                let id = CaramelVoice.id(speaker, .normal)
                HStack {
                    Text(VoiceCatalog.voices(for: model).first { $0.id == id }?.name ?? "")
                    Spacer()
                    SampleButton(model: model, voice: id)
                }
            }
            Button("Hear Every Tone") { hearingVoices = true }
            if pro.ownsPro, let variant, !models.isInstalled(variant) { download(variant) }
        }
        .skyRow()
    }

    @ViewBuilder private func download(_ variant: ModelVariant) -> some View {
        switch models.downloads[variant.id] {
        case .downloading(let progress)?:
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: progress.fraction)
                Text(progress.label).font(.caption).monospacedDigit().foregroundStyle(Theme.secondaryText)
            }
        case .failed(let message)?:
            Text(message).font(.footnote).foregroundStyle(Theme.warning)
            Button("Try Again") { models.clearError(variant); models.download(variant) }
        case nil:
            Button("Download \(variant.model.displayName), \(SizeFormatter.string(fromBytes: variant.downloadBytes))") { models.download(variant) }
                .disabled(!models.verdict(for: variant).isOK)
            if models.memoryFit(for: variant) != .comfortable {
                MemoryFitBadge(fit: models.memoryFit(for: variant))
            } else if let reason = models.verdict(for: variant).reason {
                Text(reason).font(.footnote).foregroundStyle(Theme.warning)
            }
        }
    }

    private var benefits: some View {
        Section("What you get") {
            Benefit(icon: "person.wave.2", title: "More natural voices",
                    detail: "\(Self.proVoices) more voices that sound closer to a real person.")
            Benefit(icon: "text.alignleft", title: "No length limit",
                    detail: "Read a whole chapter in one go. Without Pro, a reading can be up to 5,000 characters.")
            Benefit(icon: "text.badge.plus", title: "Queue",
                    detail: "Line up texts and they're read one after another into your Library.")
            Benefit(icon: "waveform.badge.mic", title: "Your own voice",
                    detail: "Record 10 to 30 seconds of someone speaking, with their permission, and it reads in that voice.")
            Benefit(icon: "square.and.arrow.down", title: "Import voice models",
                    detail: "Add voices from Hugging Face or from a file on your device.")
            Benefit(icon: "play.slash", title: "No ads",
                    detail: "You never need to watch an ad to use a voice.")
        }
        .skyRow()
    }

    private var purchase: some View {
        Section {
            if pro.ownsPro {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Pro is active", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                    if let status = pro.statusLine {
                        Text(status).font(.subheadline).foregroundStyle(Theme.secondaryText)
                    }
                }
                Button("Manage Subscription") {
                    #if os(iOS)
                    managing = true
                    #else
                    // The Mac has no in-app sheet for this; the App Store's subscriptions page does the same.
                    openURL(URL(string: "https://apps.apple.com/account/subscriptions")!)
                    #endif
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
                ForEach(ProStore.Plan.allCases) { plan in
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
