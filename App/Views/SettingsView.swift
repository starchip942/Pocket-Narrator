import SwiftUI
import TTSCore

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ModelStore.self) private var models
    @Environment(ProStore.self) private var pro
    @Environment(AdsManager.self) private var ads
    @Environment(GenerationController.self) private var controller
    @State private var feedbackMessage = ""
    @State private var feedbackKind = Feedback.Kind.bug
    @State private var showsFeedback = StoreDemo.showsFeedback

    var body: some View {
        @Bindable var settings = settings
        @Bindable var pro = pro

        StarryScreen(title: "Settings") {
            List {
                Section {
                    NavigationLink { ProView() } label: {
                        LabeledContent("Pro", value: pro.ownsPro ? "Active" : (pro.hasPrices ? pro.pricePerPeriod : ""))
                    }
                    Button("Restore Purchases") { Task { await pro.restore() } }
                } footer: {
                    if let message = pro.message { Text(message) }
                }
                .skyRow()

                if pro.canTestUnlock {
                    Section {
                        Toggle("Unlock Pro for testing", isOn: $pro.testUnlock)
                    } header: {
                        Text("Testing")
                    } footer: {
                        Text("Only in test copies of the app. Nothing is bought.")
                    }
                    .skyRow()
                }

                VoiceQualitySection()

                ExportSection()

                Section {
                    NavigationLink("Downloaded models") { MyModelsView() }
                    Toggle("Download on Wi-Fi only", isOn: $settings.wifiOnlyDownloads)
                } header: {
                    Text("Storage")
                } footer: {
                    Text("\(SizeFormatter.string(fromBytes: models.device.freeDiskBytes)) free")
                }
                .skyRow()

                Section {
                    NavigationLink("Report a bug or suggestion") { feedback }
                    NavigationLink("Acknowledgements") { AcknowledgementsView() }
                    Link("Privacy Policy", destination: AppConfig.privacyPolicyURL)
                    if ads.privacyOptionsRequired {
                        Button("Ad Privacy Choices") { Task { await ads.presentPrivacyOptions() } }
                    }
                } footer: {
                    Text("\(AppConfig.appName) \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                }
                .skyRow()
            }
            .scrollContentBackground(.hidden)
            .readableWidth()
            .onAppear { models.refresh() }
            .onChange(of: settings.wifiOnlyDownloads) { models.followWiFiSetting() }
            .navigationDestination(isPresented: $showsFeedback) { feedback } // only CI's screenshot opens it this way
        }
    }

    private var feedback: some View { FeedbackView(message: $feedbackMessage, kind: $feedbackKind) }
}

/// The file type and sample rate of exported files. In Settings, and in the voice sheet's Voice settings.
struct ExportSection: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Section {
            Picker("File type", selection: $settings.exportFormat) {
                ForEach(AudioExporter.supportedFormats) { Text($0.label).tag($0) }
            }
            Picker("Sample rate", selection: $settings.exportSampleRate) {
                ForEach(ExportSampleRate.allCases) { Text($0.label).tag($0) }
            }
        } header: {
            Text("Exported files")
        } footer: {
            Text("Used when you export from the Library. 48 kHz sounds best, 24 kHz makes smaller files.")
        }
        .skyRow()
    }
}

/// Each model's quality. In Settings, and in the voice sheet's Voice settings.
struct VoiceQualitySection: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Section {
            ForEach(ModelID.available) { model in
                NavigationLink { PrecisionView(model: model) } label: {
                    LabeledContent(model.displayName, value: settings.precision(for: model).shortLabel)
                }
            }
        } header: {
            Text("Voice quality")
        } footer: {
            Text("High Quality is right for almost everyone. Compact uses less space and memory.")
        }
        .skyRow()
    }
}

/// Precision options for one model, each with its download size and memory use.
struct PrecisionView: View {
    let model: ModelID
    @Environment(AppSettings.self) private var settings
    @Environment(ModelStore.self) private var models
    @Environment(GenerationController.self) private var controller

    var body: some View {
        ZStack {
            StarfieldView()
            List {
                Section {
                    ForEach(ModelCatalog.variants(for: model)) { variant in
                        row(variant)
                    }
                } footer: {
                    Text("If the version you pick isn't downloaded yet, the app keeps using one you already have until you download it in Voices.")
                }
                .skyRow()
            }
            .scrollContentBackground(.hidden)
            .readableWidth()
        }
        .navigationTitle(model.displayName)
        .inlineTitle()
    }

    private func row(_ variant: ModelVariant) -> some View {
        let verdict = models.verdict(for: variant)
        let selected = settings.precision(for: model) == variant.precision
        let enabled = verdict.isOK && !controller.isBusy
        return Button {
            settings.setPrecision(variant.precision, for: model)
        } label: {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(variant.precision.label).foregroundStyle(enabled ? Theme.primaryText : Theme.secondaryText)
                    Text(variant.precision.explanation).font(.caption).foregroundStyle(Theme.secondaryText)
                    Text(sizeLine(variant)).font(.caption).monospacedDigit().foregroundStyle(Theme.secondaryText)
                    if variant.isAvailable, models.memoryFit(for: variant) != .comfortable {
                        MemoryFitBadge(fit: models.memoryFit(for: variant))
                    } else if let reason = verdict.reason {
                        Text(reason).font(.caption).foregroundStyle(Theme.warning)
                    }
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sizeLine(_ variant: ModelVariant) -> String {
        let size = SizeFormatter.string(fromBytes: variant.downloadBytes)
        let ram = SizeFormatter.string(fromBytes: variant.ramBytes)
        if variant.isBundled || (variant.comesWithApp && models.isInstalled(variant)) { return "\(size), included · about \(ram) of memory" }
        if models.isInstalled(variant) { return "\(size), downloaded · about \(ram) of memory" }
        return "\(size) download · about \(ram) of memory"
    }
}
