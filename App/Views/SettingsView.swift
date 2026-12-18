import SwiftUI
import TTSCore

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ModelStore.self) private var models
    @Environment(ProStore.self) private var pro
    @Environment(AdsManager.self) private var ads
    @Environment(GenerationController.self) private var controller

    var body: some View {
        @Bindable var settings = settings
        @Bindable var pro = pro

        StarryScreen(title: "Settings") {
            List {
                Section {
                    NavigationLink { ProView() } label: {
                        LabeledContent("Pro", value: pro.ownsPro ? "Active" : pro.pricePerPeriod)
                    }
                    Button("Restore Purchases") { Task { await pro.restore() } }
                } footer: {
                    if let message = pro.message { Text(message) }
                }
                .skyRow()

                if AppConfig.isTestBuild {
                    Section {
                        Toggle("Unlock Pro for testing", isOn: $pro.testUnlock)
                    } header: {
                        Text("Testing")
                    } footer: {
                        Text("Only in test copies of the app. Nothing is bought.")
                    }
                    .skyRow()
                }

                Section {
                    ForEach(ModelID.available) { model in
                        NavigationLink { PrecisionView(model: model) } label: {
                            LabeledContent(model.displayName, value: settings.precision(for: model).shortLabel)
                        }
                    }
                } header: {
                    Text("Voice quality")
                } footer: {
                    Text("Highest Quality sounds best. Compact uses less space and memory.")
                }
                .skyRow()

                Section("Audio") {
                    Picker("Export format", selection: $settings.exportFormat) {
                        ForEach(AudioExporter.supportedFormats) { Text($0.label).tag($0) }
                    }
                    Toggle(isOn: $settings.playWhileGenerating) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Play while it's being made")
                            Text("Starts sooner, but may pause between parts on slower devices.")
                                .font(.caption).foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
                .skyRow()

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
            .onAppear { models.refresh() }
        }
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
        if variant.isBundled || variant.comesWithApp { return "\(size), included · about \(ram) of memory" }
        if models.isInstalled(variant) { return "\(size), downloaded · about \(ram) of memory" }
        return "\(size) download · about \(ram) of memory"
    }
}
