import SwiftUI
import TTSCore

/// Screen scaffold: star field behind a standard navigation stack.
struct StarryScreen<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationStack {
            ZStack {
                StarfieldView()
                content
            }
            .navigationTitle(title)
            // iPad: a centred title over the centred list, like Create.
            .navigationBarTitleDisplayMode(sizeClass == .regular ? .inline : .automatic)
            .toolbar {
                ToolbarItem(placement: .trailingBar) { ProDiamondButton() }
            }
        }
    }
}

extension View {
    /// Keeps a list as wide as Create's text box on iPad, instead of stretching its rows across the whole screen.
    func readableWidth() -> some View { modifier(ReadableWidth()) }
}

private struct ReadableWidth: ViewModifier {
    static let width: CGFloat = 668
    @State private var available: CGFloat = 0

    func body(content: Content) -> some View {
        content
            // nil: the list's own margins.
            .contentMargins(.horizontal, available > Self.width + 32 ? (available - Self.width) / 2 : nil, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 }
    }
}

/// Marks Pro models. Free models get no badge: "free" is the normal case.
struct ProBadge: View {
    var body: some View {
        Text("PRO")
            .font(.caption2.weight(.semibold))
            .tracking(0.6)
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.accent.opacity(0.6), lineWidth: 1))
            .accessibilityLabel("Pro")
    }
}

/// Next to a model that just arrived.
struct NewBadge: View {
    var body: some View {
        Text("NEW")
            .font(.caption2.weight(.semibold))
            .tracking(0.6)
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.gold))
            .accessibilityLabel("New")
    }
}

/// A model's name as a list row; tapping it opens or folds what's below it.
struct ModelHeaderRow: View {
    let model: ModelID
    let expanded: Bool
    /// Under the name, for example the chosen voice.
    var detail: String? = nil
    /// What opening it shows, for VoiceOver.
    let contents: String
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(model.displayName).font(.title3.bold()).foregroundStyle(Theme.primaryText)
                        if model.tier == .pro { ProBadge() }
                        if model == .proDefault { NewBadge() }
                    }
                    if let detail {
                        Text(detail).font(.subheadline).foregroundStyle(Theme.accent)
                    }
                }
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
        .accessibilityHint(expanded ? "Hides \(contents)" : "Shows \(contents)")
    }
}

/// Plays a bundled sample clip; hidden when the voice has none.
struct SampleButton: View {
    let model: ModelID
    let voice: String
    @Environment(ClipPlayer.self) private var clips

    var body: some View {
        if let url = VoiceCatalog.sampleURL(model: model, voice: voice) {
            let playing = clips.playingURL == url
            Button {
                clips.toggle(url)
            } label: {
                Image(systemName: playing ? "stop.fill" : "play.fill")
                    .font(.footnote)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Theme.separator))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel(playing ? "Stop sample" : "Play sample")
        }
    }
}

/// Gets a model right where it's needed: its Download button, then the progress with Cancel, or what went wrong.
struct ModelDownload: View {
    let variant: ModelVariant
    /// The main action of a sheet, instead of a list row.
    var prominent = false
    @Environment(ModelStore.self) private var models

    var body: some View {
        switch models.downloads[variant.id] {
        case .downloading(let progress)?:
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: progress.fraction)
                Text(progress.label).font(.caption).monospacedDigit().foregroundStyle(Theme.secondaryText)
                WaitingForWiFi(variant: variant)
            }
            Button("Cancel Download", role: .destructive) { models.cancelDownload(variant) }
                .frame(minHeight: prominent ? 44 : nil)
        case .failed(let message)?:
            Text(message).font(.footnote).foregroundStyle(Theme.warning)
            button("Try Again")
        case nil:
            button("Download \(variant.model.displayName), \(SizeFormatter.string(fromBytes: variant.downloadBytes))")
            if models.memoryFit(for: variant) != .comfortable {
                MemoryFitBadge(fit: models.memoryFit(for: variant))
            } else if let reason = models.verdict(for: variant).reason {
                Text(reason).font(.footnote).foregroundStyle(Theme.warning)
            }
        }
    }

    @ViewBuilder private func button(_ title: String) -> some View {
        let button = Button(title) {
            models.clearError(variant)
            models.download(variant)
        }
        .disabled(!models.verdict(for: variant).isOK)
        if prominent { button.buttonStyle(.primary) } else { button }
    }
}

/// Under a download's progress when it's held back until there's Wi-Fi. Apple's own packs don't follow that setting.
struct WaitingForWiFi: View {
    let variant: ModelVariant
    @Environment(AppSettings.self) private var settings

    var body: some View {
        if variant.assetPack == nil, settings.wifiOnlyDownloads, NetworkWatch.shared.onMobileData {
            Text("Waiting for Wi-Fi. To use mobile data, turn off Download on Wi-Fi only in Settings.")
                .font(.caption).foregroundStyle(Theme.warning)
        }
    }
}

/// Explains why playback couldn't start, with the one action that fixes it.
struct BlockerSheet: View {
    let blocker: GenerationController.Blocker
    @Environment(\.dismiss) private var dismiss
    @Environment(ProStore.self) private var pro
    @Environment(AdsManager.self) private var ads
    @Environment(AppSettings.self) private var settings
    @Environment(ModelStore.self) private var models
    @Environment(GenerationController.self) private var controller
    /// Subscribing always happens on the Pro page, where the price, renewal terms and links are shown.
    @State private var showingPro = false

    var body: some View {
        ScrollView { // large text sizes don't fit otherwise
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.title2.bold())
                Text(message).foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) { actions.padding(.horizontal, 24).padding(.bottom, 24) }
        .background(Theme.surface)
        .sheet(isPresented: $showingPro) {
            NavigationStack { ProView(showsDone: true) }
                .presentationDragIndicator(.visible)
        }
        .onAppear { ads.message = nil; ads.askedFor = nil } // from an earlier ad
        .onChange(of: pro.ownsPro) { _, owns in
            if owns { dismiss() }
        }
        .presentationDragIndicator(.visible)
        // Downloaded: back to the text, ready to play.
        .onChange(of: downloadFinished) { _, finished in
            if finished { dismiss() }
        }
    }

    private var downloadFinished: Bool {
        if case .needsDownload(let model) = blocker { return models.variantToRun(model) != nil }
        return false
    }

    /// An ad is offered only when the try can be used right after it.
    private func canTry(_ model: ModelID) -> Bool {
        AdsManager.isAvailable && models.variantToRun(model) != nil && !settings.hasAllTries(for: model)
    }

    /// The free voice has to be ready, so the reading can start right after the ad.
    private var canReadAfterAd: Bool {
        AdsManager.isAvailable && models.variantToRun(settings.selectedModel) != nil
    }

    private func adButton(_ title: String, onEarned: @escaping @MainActor () -> Void,
                          onClosed: @escaping @MainActor () -> Void, onNoAd: (@MainActor () -> Void)? = nil) -> some View {
        Button {
            Task {
                await ads.watch(isWanted: { controller.blocker == blocker }, onEarned: onEarned, onClosed: onClosed,
                                onNoAd: onNoAd)
            }
        } label: {
            HStack(spacing: 8) {
                if ads.isPreparing { ProgressView() }
                Text(ads.isPreparing ? "Loading the ad" : title)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .disabled(ads.isPreparing)
    }

    private var title: String {
        switch blocker {
        case .needsPro(let m): return "\(m.displayName) is a Pro voice"
        case .trialTextTooLong: return "This text is too long for a free try"
        case .freeTextTooLong(_, let limit): return "Free voices read up to \(limit.formatted()) characters"
        case .needsDownload(let m): return "Download \(m.displayName) first"
        case .notSupportedOnDevice(let m): return "\(m.displayName) doesn't run on this device"
        case .notInThisBuild(let m): return "\(m.displayName) isn't available yet"
        case .importNeedsPro(let name): return "\(name) needs Pro"
        case .importUnavailable(let name): return "\(name) can't run in this version"
        case .queueNeedsPro: return "Queueing texts is part of Pro"
        }
    }

    private var message: String {
        switch blocker {
        case .needsPro(let model):
            let ad = canTry(model)
                ? " You can also watch an ad to try it on up to \(AccessPolicy.trialCharacterLimit.formatted()) characters." : ""
            return "Pro includes \(ModelID.proModelNames) with no length limit. \(pro.offerSummary).\(ad)"
        case .trialTextTooLong(let limit):
            return "A free try covers up to \(limit) characters. Shorten the text, or get Pro for any length."
        case .freeTextTooLong:
            return canReadAfterAd
                ? "Watch an ad and this whole text is read. Pro reads any length without ads. \(pro.offerSummary)."
                : "Shorten the text or split it into parts. Pro reads any length. \(pro.offerSummary)."
        case .needsDownload(let m):
            let size = models.variantToShow(m).map { SizeFormatter.string(fromBytes: $0.downloadBytes) } ?? ""
            return "It's a one-time \(size) download. After that it works offline. You can close this and keep using the app meanwhile."
        case .notSupportedOnDevice:
            return "It needs more memory than this device has. Kokoro works on every supported device."
        case .notInThisBuild:
            return "It will arrive in an update."
        case .importNeedsPro:
            return "Imported models and your own voices are part of Pro. \(pro.offerSummary)."
        case .queueNeedsPro:
            return "Line up as many texts as you like and they're read one after another into your Library. \(pro.offerSummary)."
        case .importUnavailable:
            return "This version of the app can't run this kind of model. It stays in your list for a later update."
        }
    }

    @ViewBuilder private var actions: some View {
        switch blocker {
        case .needsPro(let model):
            VStack(spacing: 12) {
                Button(pro.seeProTitle) { showingPro = true }
                    .buttonStyle(.primary)
                if canTry(model) {
                    adButton("Watch an ad to try once", onEarned: { settings.addTry(for: model) }, onClosed: { dismiss() })
                }
                if let message = ads.message {
                    Text(message).font(.footnote).foregroundStyle(Theme.secondaryText)
                }
            }
        case .freeTextTooLong(let text, _):
            VStack(spacing: 12) {
                Button(pro.seeProTitle) { showingPro = true }
                    .buttonStyle(.primary)
                if canReadAfterAd {
                    adButton("Watch an ad to read it all", onEarned: { controller.addLongTextPass(for: text) }, onClosed: {
                        dismiss()
                        controller.speak(text)
                    }, onNoAd: {
                        // Google's lack of ads isn't the person's fault: read it anyway.
                        controller.addLongTextPass(for: text)
                        dismiss()
                        controller.speak(text)
                    })
                }
                if let message = ads.message {
                    Text("\(message) Your text is still in the box.").font(.footnote).foregroundStyle(Theme.secondaryText)
                }
            }
        case .importNeedsPro, .queueNeedsPro:
            VStack(spacing: 12) {
                Button(pro.seeProTitle) { showingPro = true }
                    .buttonStyle(.primary)
            }
        case .needsDownload(let model):
            VStack(spacing: 12) {
                if let variant = models.variantToShow(model) { ModelDownload(variant: variant, prominent: true) }
            }
        default:
            Button("OK") { dismiss() }
                .buttonStyle(.primary)
        }
    }
}

/// Yellow or red exclamation next to a model that's a tight fit, or too big, for this device's memory.
/// Nothing is shown when it fits easily.
struct MemoryFitBadge: View {
    let fit: DeviceCapability.MemoryFit
    var showsText = true

    private var device: String {
        Platform.deviceName
    }

    var body: some View {
        switch fit {
        case .comfortable:
            EmptyView()
        case .tight:
            badge("exclamationmark.triangle.fill", Theme.tightFit,
                  "Tight fit on this \(device). Close other apps if it stops.")
        case .tooLarge:
            badge("exclamationmark.octagon.fill", Theme.tooLarge,
                  "Needs more memory than this \(device) has.")
        }
    }

    @ViewBuilder private func badge(_ symbol: String, _ color: Color, _ text: String) -> some View {
        if showsText {
            Label(text, systemImage: symbol)
                .font(.footnote)
                .foregroundStyle(color)
        } else {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .accessibilityLabel(text)
        }
    }
}
