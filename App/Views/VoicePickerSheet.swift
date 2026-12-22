import SwiftUI
import TTSCore

/// Pull-up sheet for choosing the voice. One model at a time (segmented control), voices grouped by accent,
/// each with a sample. Opened from the Speak screen's bottom bar, and from Voices to browse one model.
struct VoicePickerSheet: View {
    /// When set, the sheet only browses this model (from the Voices tab) and doesn't show playback settings.
    var browsing: ModelID? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @Environment(ClipPlayer.self) private var clips
    @Environment(ImportStore.self) private var imports
    @Environment(CustomVoiceStore.self) private var customVoices
    @Environment(ModelStore.self) private var models
    @Environment(ProStore.self) private var pro
    @State private var shownModel: ModelID = .kokoro

    var body: some View {
        @Bindable var settings = settings

        NavigationStack {
            List {
                if browsing == nil {
                    Picker("Model", selection: $shownModel) {
                        ForEach(ModelID.available) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                if !EngineRegistry.isIncluded(shownModel) {
                    Section {
                        Text("Not available yet. You can listen to the sample.")
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .skyRow()
                }

                if let missing = missingModel {
                    Section { ModelDownload(variant: missing) }
                        .skyRow()
                }

                let favorites = options(settings.favorites(for: shownModel))
                if !favorites.isEmpty {
                    Section("Favorites") {
                        ForEach(favorites) { voice in row(voice) }
                    }
                    .skyRow()
                }
                let recents = options(settings.recents(for: shownModel)).filter { !settings.isFavorite(shownModel, $0.id) }
                if browsing == nil, !recents.isEmpty {
                    Section("Recent") {
                        ForEach(recents.prefix(3)) { voice in row(voice) }
                    }
                    .skyRow()
                }

                let mine = customVoices.options(for: shownModel)
                if !mine.isEmpty {
                    Section("Your voices") {
                        ForEach(mine) { voice in row(voice) }
                    }
                    .skyRow()
                }

                ForEach(VoiceCatalog.groups(for: shownModel), id: \.name) { group in
                    Section(group.name) {
                        ForEach(group.voices) { voice in
                            row(voice)
                        }
                    }
                    .skyRow()
                }

                if browsing == nil, !imports.items.isEmpty {
                    Section("Imported") {
                        ForEach(imports.items) { item in
                            Button {
                                settings.selectedImportID = item.id
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name).foregroundStyle(Theme.primaryText)
                                        Text(item.kind.displayName).font(.caption).foregroundStyle(Theme.secondaryText)
                                    }
                                    Spacer()
                                    if settings.selectedImportID == item.id {
                                        Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .skyRow()
                }

                if browsing == nil, settings.selectedImportID != nil || settings.selectedModel.hasSpeedControl {
                    Section("Playback") {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Speed")
                                Spacer()
                                Text("\(settings.speed, specifier: "%.2f")×").monospacedDigit().foregroundStyle(Theme.secondaryText)
                            }
                            Slider(value: $settings.speed, in: 0.6...1.6, step: 0.05) {
                                Text("Speed")
                            } minimumValueLabel: {
                                Image(systemName: "tortoise").foregroundStyle(Theme.secondaryText)
                            } maximumValueLabel: {
                                Image(systemName: "hare").foregroundStyle(Theme.secondaryText)
                            }
                        }
                    }
                    .skyRow()
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(browsing.map { "\($0.displayName) voices" } ?? "Voice")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { shownModel = browsing ?? settings.selectedModel }
            .onDisappear { clips.stopSample() }
        }
    }

    /// The shown model's download, if it isn't on this device yet. A locked Pro model needs Pro first.
    private var missingModel: ModelVariant? {
        guard EngineRegistry.isIncluded(shownModel), shownModel.tier == .free || pro.ownsPro,
              models.variantToRun(shownModel) == nil else { return nil }
        return models.variantToShow(shownModel)
    }

    /// Voice options for stored IDs, in order, skipping any that no longer exist (a deleted custom voice).
    private func options(_ ids: [String]) -> [VoiceOption] {
        let all = VoiceCatalog.voices(for: shownModel) + customVoices.options(for: shownModel)
        return ids.compactMap { id in all.first { $0.id == id } }
    }

    private func row(_ voice: VoiceOption) -> some View {
        let model = shownModel
        let selected = settings.selectedImportID == nil && settings.selectedModel == model
            && (settings.voice(for: model) ?? VoiceCatalog.defaultVoice(for: model)) == voice.id
        return HStack(spacing: 12) {
            Button {
                settings.selectBuiltIn(model, voice: voice.id)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(voice.name).foregroundStyle(Theme.primaryText)
                        Text(voice.detail).font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!EngineRegistry.isIncluded(model))
            .accessibilityAddTraits(selected ? .isSelected : [])
            let favorite = settings.isFavorite(model, voice.id)
            Button {
                settings.toggleFavorite(model, voice.id)
            } label: {
                Image(systemName: favorite ? "star.fill" : "star")
                    .foregroundStyle(favorite ? Theme.accent : Theme.secondaryText)
                    .frame(minWidth: 36, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(favorite ? "Remove \(voice.name) from favorites" : "Add \(voice.name) to favorites")
            SampleButton(model: model, voice: voice.id)
        }
    }
}
