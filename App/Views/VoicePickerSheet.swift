import SwiftUI
import TTSCore

/// Pull-up sheet for choosing the voice. The models are stacked; tapping one opens its voices below it, grouped by
/// accent, each with a sample. A switch at the top goes to the voice settings. Opened from Create's voice button, and
/// from Voices to browse one model.
struct VoicePickerSheet: View {
    /// When set, the sheet only browses this model (from the Voices tab) and doesn't show playback settings.
    var browsing: ModelID? = nil

    private enum Page { case voices, settings }

    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @Environment(ClipPlayer.self) private var clips
    @Environment(ImportStore.self) private var imports
    @Environment(CustomVoiceStore.self) private var customVoices
    @Environment(ModelStore.self) private var models
    @Environment(ProStore.self) private var pro
    @State private var page = Page.voices
    /// The model whose voices are showing. One at a time, so the others stay close.
    @State private var openModel: ModelID?

    var body: some View {
        NavigationStack {
            List {
                if let browsing {
                    browsingSections(browsing)
                } else if page == .voices {
                    ForEach(ModelID.available) { modelSection($0) }
                    importedSection
                } else {
                    speedSection
                    ExportSection()
                    VoiceQualitySection()
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(browsing.map { "\($0.displayName) voices" } ?? "Voice")
            .inlineTitle()
            .toolbar {
                if browsing == nil {
                    ToolbarItem(placement: .principal) {
                        Picker("Show", selection: $page) {
                            Text("Voices").tag(Page.voices)
                            Text("Voice settings").tag(Page.settings)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 230)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: page) { clips.stopSample() }
            .onDisappear { clips.stopSample() }
        }
    }

    // MARK: Voices

    /// One model, folded to its name and, if it's the one in use, the chosen voice.
    private func modelSection(_ model: ModelID) -> some View {
        let open = openModel == model
        return Section {
            ModelHeaderRow(model: model, expanded: open, detail: chosenVoice(of: model), contents: "its voices") {
                withAnimation(.snappy(duration: 0.25)) { openModel = open ? nil : model }
            }
            if open {
                notices(model)
                ForEach(groups(for: model), id: \.name) { group in
                    Text(group.name)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.voices) { row($0, of: model) }
                }
            }
        }
        .skyRow()
    }

    @ViewBuilder private func browsingSections(_ model: ModelID) -> some View {
        if !EngineRegistry.isIncluded(model) || missingModel(model) != nil {
            Section { notices(model) }
                .skyRow()
        }
        ForEach(groups(for: model), id: \.name) { group in
            Section(group.name) {
                ForEach(group.voices) { row($0, of: model) }
            }
            .skyRow()
        }
    }

    /// Above a model's voices: not in this version yet, or not downloaded yet.
    @ViewBuilder private func notices(_ model: ModelID) -> some View {
        if !EngineRegistry.isIncluded(model) {
            Text("Not available yet. You can listen to the sample.")
                .foregroundStyle(Theme.secondaryText)
        }
        if let missing = missingModel(model) { ModelDownload(variant: missing) }
    }

    @ViewBuilder private var importedSection: some View {
        if !imports.items.isEmpty {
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
    }

    // MARK: Voice settings

    private var speedSection: some View {
        @Bindable var settings = settings
        let hasSpeed = settings.selectedImportID != nil || settings.selectedModel.hasSpeedControl
        return Section {
            HStack(spacing: 12) {
                Text("Speed")
                Slider(value: $settings.speed, in: 0.6...1.6, step: 0.05) { Text("Speed") }
                Text("\(settings.speed, specifier: "%.2f")×").monospacedDigit().foregroundStyle(Theme.secondaryText)
            }
            .disabled(!hasSpeed)
        } footer: {
            if !hasSpeed { Text("\(settings.selectedModel.displayName) doesn't have a speed setting.") }
        }
        .skyRow()
    }

    // MARK: Data

    private func selectedVoice(of model: ModelID) -> String {
        settings.voice(for: model) ?? VoiceCatalog.defaultVoice(for: model)
    }

    private func isInUse(_ model: ModelID) -> Bool {
        settings.selectedImportID == nil && settings.selectedModel == model
    }

    /// The chosen voice's name, for the model in use only.
    private func chosenVoice(of model: ModelID) -> String? {
        isInUse(model) ? options([selectedVoice(of: model)], for: model).first?.name : nil
    }

    /// A model's voices in the order they're shown: favorites, recent, your own, then by accent.
    private func groups(for model: ModelID) -> [(name: String, voices: [VoiceOption])] {
        let favorites = options(settings.favorites(for: model), for: model)
        let recents = browsing != nil ? [] : options(settings.recents(for: model), for: model)
            .filter { !settings.isFavorite(model, $0.id) }
        let first: [(name: String, voices: [VoiceOption])] = [
            (name: "Favorites", voices: favorites),
            (name: "Recent", voices: Array(recents.prefix(3))),
            (name: "Your voices", voices: customVoices.options(for: model)),
        ]
        return first.filter { !$0.voices.isEmpty } + VoiceCatalog.groups(for: model)
    }

    /// The model's download, if it isn't on this device yet. A locked Pro model needs Pro first.
    private func missingModel(_ model: ModelID) -> ModelVariant? {
        guard EngineRegistry.isIncluded(model), model.tier == .free || pro.ownsPro,
              models.variantToRun(model) == nil else { return nil }
        return models.variantToShow(model)
    }

    /// Voice options for stored IDs, in order, skipping any that no longer exist (a deleted custom voice).
    private func options(_ ids: [String], for model: ModelID) -> [VoiceOption] {
        let all = VoiceCatalog.voices(for: model) + customVoices.options(for: model)
        return ids.compactMap { id in all.first { $0.id == id } }
    }

    private func row(_ voice: VoiceOption, of model: ModelID) -> some View {
        let selected = isInUse(model) && selectedVoice(of: model) == voice.id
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
