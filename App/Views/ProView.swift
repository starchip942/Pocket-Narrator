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



    var body: some View {
        ZStack {
            StarfieldView()
            List {
                header
                benefits
                purchase
            }
            .scrollContentBackground(.hidden)
        }
        .inlineTitle()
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

    // MARK: Sections

    private var header: some View {
        Section {
            VStack(spacing: 10) {
                ProGem(size: 64)
                Text("Pro").font(.largeTitle.bold())
                Text(pro.ownsPro ? "Everything below is unlocked." : "\(pro.offerSummary). Cancel anytime.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .listRowBackground(Color.clear)
        }
    }

    private var benefits: some View {
        Section("What you get") {
            Benefit(icon: "person.wave.2", title: "More natural voices",
                    detail: "33 more voices that sound closer to a real person.")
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
        } footer: {
            VStack(alignment: .leading, spacing: 10) {
                if let message = pro.message { Text(message) }
                if !pro.ownsPro {
                    Text(pro.terms)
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
