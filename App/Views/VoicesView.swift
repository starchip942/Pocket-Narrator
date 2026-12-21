import SwiftUI
import TTSCore

/// The models: what each sounds like, what it costs in storage, and how to get it.
struct VoicesView: View {
    var body: some View {
        StarryScreen(title: "Voices") {
            List {
                Section {
                    NavigationLink { ImportView() } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Your Voices")
                                Text("Make a voice from your own recording")
                                    .font(.caption).foregroundStyle(Theme.secondaryText)
                            }
                        } icon: {
                            ProGem(size: 20)
                        }
                    }
                }
                .skyRow()
                ForEach(ModelID.available) { model in
                    ModelSection(model: model)
                }
            }
            .scrollContentBackground(.hidden)
        }
    }
}

/// One model, folded to its name by default so the page stays short; tap the name to open it.
struct ModelSection: View {
    let model: ModelID
    @State private var expanded = false
    @Environment(AppSettings.self) private var settings
    @Environment(ModelStore.self) private var models
    @Environment(ProStore.self) private var pro
    @Environment(AdsManager.self) private var ads
    @State private var browsingVoices = false
    @State private var showingPro = false

    private var variant: ModelVariant? { models.variantToShow(model) }
    private var included: Bool { EngineRegistry.isIncluded(model) }
    private var locked: Bool { model.tier == .pro && !pro.ownsPro }

    var body: some View {
        Section {
            headerRow
                .onAppear { if StoreDemo.isOn && model == .kokoro { expanded = true } }
            if expanded {
                voicesRow
                statusRow
                actionRows
            }
        }
        .skyRow()
        .sheet(isPresented: $browsingVoices) {
            VoicePickerSheet(browsing: model)
                .presentationDetents([.medium, .large])
                .macSheetSize()
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showingPro) {
            NavigationStack { ProView(showsDone: true) }
                .macSheetSize(width: 520, height: 680)
                .presentationDragIndicator(.visible)
        }
    }

    /// The model's name; tapping it opens or folds the rest.
    private var headerRow: some View {
        Button {
            withAnimation(.snappy(duration: 0.25)) { expanded.toggle() }
        } label: {
            HStack(spacing: 8) {
                Text(model.displayName).font(.title3.bold()).foregroundStyle(Theme.primaryText)
                if model.tier == .pro { ProBadge() }
                if model == .proDefault { NewBadge() }
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .rotationEffect(.degrees(expanded ? 0 : -90))
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded ? "Open" : "Closed")
        .accessibilityHint(expanded ? "Hides this model's voices and download" : "Shows this model's voices and download")
    }

    /// One row: hear the default voice, or open the sheet with every voice.
    private var voicesRow: some View {
        let count = VoiceCatalog.speakerCount(for: model)
        let defaultVoice = VoiceCatalog.defaultVoice(for: model)
        let defaultName = VoiceCatalog.voices(for: model).first { $0.id == defaultVoice }?.name ?? defaultVoice
        return HStack(spacing: 12) {
            Button {
                browsingVoices = true
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model == .caramel2 ? "\(count) voices, \(CaramelVoice.Tone.allCases.count) tones each" : count == 1 ? "1 voice" : "\(count) voices")
                            .foregroundStyle(Theme.primaryText)
                        Text("Sample: \(defaultName)").font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            SampleButton(model: model, voice: defaultVoice)
        }
    }

    // MARK: Status

    @ViewBuilder private var statusRow: some View {
        if !included {
            Text("Coming in an update.").foregroundStyle(Theme.secondaryText)
        } else if let variant {
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent(variant.precision.label, value: sizeText(variant))
                if variant.isAvailable, models.memoryFit(for: variant) != .comfortable {
                    MemoryFitBadge(fit: models.memoryFit(for: variant))
                } else if let reason = models.verdict(for: variant).reason {
                    Text(reason).font(.footnote).foregroundStyle(Theme.warning)
                }
                switch models.downloads[variant.id] {
                case .downloading(let progress)?:
                    ProgressView(value: progress.fraction)
                    Text(progress.label).font(.caption).monospacedDigit().foregroundStyle(Theme.secondaryText)
                case .failed(let message)?:
                    Text(message).font(.footnote).foregroundStyle(Theme.warning)
                case nil:
                    EmptyView()
                }
            }
        }
    }

    private func sizeText(_ variant: ModelVariant) -> String {
        if variant.isBundled || (variant.comesWithApp && models.isInstalled(variant)) { return "Included" }
        if models.isInstalled(variant) { return SizeFormatter.string(fromBytes: models.sizeOnDisk(variant)) }
        return SizeFormatter.string(fromBytes: variant.downloadBytes)
    }

    // MARK: Actions

    @ViewBuilder private var actionRows: some View {
        if included, let variant {
            let installed = models.isInstalled(variant)
            let downloading: Bool = { if case .downloading = models.downloads[variant.id] { return true }; return false }()
            let runnable = models.verdict(for: variant).isOK || installed

            if !installed && (!variant.isBundled || RemoteSource.forVariant(variant) != nil) {
                if downloading {
                    Button("Cancel download", role: .destructive) { models.cancelDownload(variant) }
                } else {
                    Button("Download \(SizeFormatter.string(fromBytes: variant.downloadBytes))") {
                        models.clearError(variant)
                        models.download(variant)
                    }
                    .disabled(!runnable)
                }
            }
            if locked {
                Button(pro.seeProTitle) { showingPro = true }
                    .disabled(!runnable)
                if installed && AdsManager.isAvailable {
                    let credits = settings.trialCredits[model] ?? 0
                    Button(credits > 0 ? "Watch another ad (\(credits) \(credits == 1 ? "try" : "tries") left)" : "Watch an ad to try once") {
                        Task {
                            await ads.startIfNeeded()
                            ads.show { settings.addTry(for: model) }
                        }
                    }
                    .disabled(settings.hasAllTries(for: model)) // another ad would give nothing
                    if settings.hasAllTries(for: model) {
                        Text("Use a try before watching another ad.").font(.footnote).foregroundStyle(Theme.secondaryText)
                    }
                    Text("One try is one playback of up to \(AccessPolicy.trialCharacterLimit.formatted()) characters.")
                        .font(.footnote).foregroundStyle(Theme.secondaryText)
                }
                if let message = ads.message {
                    Text(message).font(.footnote).foregroundStyle(Theme.secondaryText)
                }
            }
        }
    }
}
