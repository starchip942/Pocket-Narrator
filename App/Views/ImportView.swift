import AVFoundation
import SwiftUI
import TTSCore
import UniformTypeIdentifiers

/// Pro: your own voices (made from a recording) and imported models (Piper voices, ZONOS3-Mini folders).
struct ImportView: View {
    @Environment(ProStore.self) private var pro
    @Environment(ImportStore.self) private var imports
    @Environment(CustomVoiceStore.self) private var customVoices
    @Environment(AppSettings.self) private var settings
    @Environment(GenerationController.self) private var controller
    @Environment(ModelStore.self) private var models

    @State private var link = ""
    @State private var pickingFiles = false
    @State private var makingVoice = false
    @State private var showingPro = false
    @State private var renaming: ImportedModel?
    @State private var newName = ""
    @FocusState private var linkFocused: Bool

    var body: some View {
        ZStack {
            StarfieldView()
            List {
                if !pro.ownsPro { lockedSection }
                voicesSection
                modelsSection
                addSection
            }
            .scrollContentBackground(.hidden)
            .readableWidth()
        }
        .navigationTitle("Your Voices")
        .inlineTitle()
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.folder, .data], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { imports.importLocal(urls) }
        }
        .sheet(isPresented: $makingVoice) { NewVoiceSheet().presentationDragIndicator(.visible) }
        .sheet(isPresented: $showingPro) { NavigationStack { ProView(showsDone: true) } }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if let item = renaming { imports.rename(item, to: newName) } }
        }
    }

    // MARK: Sections

    private var lockedSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label { Text("Part of Pro") } icon: { ProGem(size: 20) }
                    .font(.headline).foregroundStyle(Theme.gold)
                Text(models.canUseOwnVoice
                     ? "Make a voice from a short recording and use it for anything you read. You can also add extra voice models."
                     : "Add extra voice models and read with them.")
                    .foregroundStyle(Theme.secondaryText)
                Button("See Pro") { showingPro = true }
                    .buttonStyle(.primary)
            }
            .padding(.vertical, 6)
        }
        .skyRow()
    }

    private var voicesSection: some View {
        Section {
            ForEach(customVoices.voices) { voice in
                let selected = settings.selectedImportID == nil && CustomVoiceStore.models.contains(settings.selectedModel)
                    && settings.voice(for: settings.selectedModel) == voice.id
                Button {
                    let best = controller.bestModelForYourVoice()
                    let model = customVoices.model(for: voice, preferring: best)
                    settings.selectBuiltIn(model, voice: voice.id)
                } label: {
                    row(title: voice.name, detail: "\(customVoices.modelsLabel(for: voice)) · made \(voice.createdAt.formatted(date: .abbreviated, time: .omitted))",
                        selected: selected)
                }
                .buttonStyle(.plain)
                .swipeActions(allowsFullSwipe: false) {
                    Button("Delete", role: .destructive) { customVoices.delete(voice) }
                }
            }
            Button {
                makingVoice = true
            } label: {
                Label("New voice from a recording", systemImage: "waveform.badge.plus")
            }
            .disabled(!pro.ownsPro || customVoices.isWorking || !models.canUseOwnVoice)
        } header: {
            Text("Your voices")
        } footer: {
            Text(!models.canUseOwnVoice ? "Your own voice is read by VoxCPM2, which needs more memory than this device has." : "Read a short text aloud for 20 to 30 seconds and the app speaks in that voice. Only use voices you have permission to use.")
        }
        .skyRow()
    }

    private var modelsSection: some View {
        Section {
            if imports.items.isEmpty {
                Text("Nothing imported yet.").foregroundStyle(Theme.secondaryText)
            }
            ForEach(imports.items) { item in
                let selected = settings.selectedImportID == item.id
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        settings.selectedImportID = item.id
                    } label: {
                        row(title: item.name, detail: detail(item), selected: selected)
                    }
                    .buttonStyle(.plain)
                    .disabled(!pro.ownsPro || controller.isBusy)
                    if selected, item.kind == .piper, item.speakers > 1 { speakerStepper(item) }
                }
                .swipeActions(allowsFullSwipe: false) {
                    Button("Delete", role: .destructive) { imports.delete(item) }
                    Button("Rename") { newName = item.name; renaming = item }
                }
                .contextMenu {
                    Button("Rename", systemImage: "pencil") { newName = item.name; renaming = item }
                    Button("Delete", systemImage: "trash", role: .destructive) { imports.delete(item) }
                }
            }
        } header: {
            Text("Imported models")
        } footer: {
            if !imports.items.isEmpty { Text("Tap a model to read with it. Choosing a voice in the voice menu switches back.") }
        }
        .skyRow()
    }

    private var addSection: some View {
        Section {
            HStack {
                TextField("Hugging Face link", text: $link)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($linkFocused)
                    .submitLabel(.go)
                    .onSubmit(importLink)
                Button("Import", action: importLink)
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || imports.isWorking)
            }
            Button {
                pickingFiles = true
            } label: {
                Label("Choose from Files", systemImage: "folder")
            }
            .disabled(imports.isWorking)
            status
        } header: {
            Text("Add a model")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text(EngineRegistry.canRunImports(of: .zonos3)
                     ? "Works with English Piper voices and ZONOS3-Mini models made for this app."
                     : "Works with English Piper voices.")
                Link("Browse English Piper voices", destination: URL(string: "https://huggingface.co/rhasspy/piper-voices/tree/main/en")!)
            }
        }
        .skyRow()
        .disabled(!pro.ownsPro)
    }

    @ViewBuilder private var status: some View {
        switch imports.phase {
        case .idle:
            EmptyView()
        case .working(let text, let progress):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(text).font(.footnote).foregroundStyle(Theme.secondaryText)
                    Spacer()
                    Button("Cancel") { imports.cancel() }.font(.footnote)
                }
                if let progress { ProgressView(value: progress) } else { ProgressView().frame(maxWidth: .infinity, alignment: .leading) }
            }
        case .choosing(let choices):
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("\(choices.count) Voices")
                        .font(.footnote).foregroundStyle(Theme.secondaryText)
                    Spacer()
                    Button("Cancel") { imports.cancel() }.font(.footnote)
                }
                ForEach(choices) { choice in
                    Button {
                        imports.choose(choice)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(choice.name).foregroundStyle(Theme.primaryText)
                                Text(choice.detail).font(.caption).foregroundStyle(Theme.secondaryText)
                            }
                            Spacer()
                            Image(systemName: "arrow.down.circle").foregroundStyle(Theme.accent)
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                        .pointerHighlight()
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Adds this voice")
                }
            }
        case .failed(let message):
            Label { Text(message) } icon: { Image(systemName: "exclamationmark.triangle") }
                .font(.footnote).foregroundStyle(Theme.warning)
                .onTapGesture { imports.clearResult() }
        case .finished(let item):
            Label("\(item.name) added", systemImage: "checkmark.circle")
                .font(.footnote).foregroundStyle(Theme.accent)
                .onTapGesture { imports.clearResult() }
        }
    }

    // MARK: Pieces

    private func row(title: String, detail: String, selected: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Theme.primaryText)
                Text(detail).font(.caption).foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            if selected {
                Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
            }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func speakerStepper(_ item: ImportedModel) -> some View {
        let current = Int(settings.importVoice(for: item.id) ?? "0") ?? 0
        return Stepper(value: Binding(get: { current }, set: { settings.setImportVoice(String($0), for: item.id) }),
                       in: 0...(item.speakers - 1)) {
            Text("Speaker \(current + 1) of \(item.speakers)").font(.subheadline).monospacedDigit()
        }
    }

    private func detail(_ item: ImportedModel) -> String {
        var parts = [item.kind.displayName, SizeFormatter.string(fromBytes: item.bytes)]
        if item.sampleRate > 0 { parts.append(String(format: "%.1f kHz", Double(item.sampleRate) / 1000)) }
        if item.speakers > 1 { parts.append("\(item.speakers) speakers") }
        return parts.joined(separator: " · ")
    }

    private func importLink() {
        linkFocused = false
        imports.importFromHuggingFace(link)
        link = ""
    }
}

/// Make a voice: name it, read the script aloud for 20–30 seconds (Record, then Stop), or pick an audio file,
/// listen back. VoxCPM2 copies it best when it fits on the device (docs/VOICE-CLONING.md).
struct NewVoiceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(CustomVoiceStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(GenerationController.self) private var controller
    @Environment(ClipPlayer.self) private var clips
    @State private var recorder = VoiceRecorder()
    @State private var name = ""
    @State private var fileURL: URL?
    @State private var pickingFile = false
    @State private var player: AVAudioPlayer?
    @State private var listening = false
    @State private var making: Task<Void, Never>?

    private var source: URL? { fileURL ?? recorder.recordedURL }
    /// A recording shorter than the minimum can't be used (a picked file is checked when the voice is made).
    private var longEnough: Bool { fileURL != nil || recorder.recordedSeconds >= CustomVoice.minSeconds }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Name, for example Mum", text: $name)
                }
                .skyRow()

                Section {
                    Text(CustomVoice.readingScript)
                        .font(.body)
                        .foregroundStyle(Theme.primaryText)
                        .padding(.vertical, 4)
                        .textSelection(.enabled)
                    recordRow
                    if source != nil, !recorder.isRecording { listenRow }
                    Button {
                        pickingFile = true
                    } label: {
                        Label(fileURL.map { "Using \($0.lastPathComponent)" } ?? "Use an audio file instead", systemImage: "doc")
                    }
                    .disabled(recorder.isRecording || store.isWorking)
                } header: {
                    Text("Read this aloud")
                } footer: {
                    Text("Read at your normal pace in a quiet room. The recording stays on this device.")
                }
                .skyRow()

                Section {
                    Button("Make Voice") { making = Task { await make() } }
                        .buttonStyle(.primary)
                        .disabled(source == nil || !longEnough || store.isWorking || recorder.isRecording)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                } footer: {
                    switch store.phase {
                    case .working(let text): Label(text, systemImage: "hourglass")
                    case .failed(let message): Text(message).foregroundStyle(Theme.warning)
                    case .idle: if let message = recorder.message { Text(message).foregroundStyle(Theme.warning) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .readableWidth()
            .background(Theme.background)
            .navigationTitle("New Voice")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { making?.cancel(); stopListening(); recorder.discard(); store.clearError(); dismiss() }
                }
            }
            .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.audio]) { result in
                if case .success(let url) = result { stopListening(); recorder.discard(); fileURL = url }
            }
            .interactiveDismissDisabled(store.isWorking || recorder.isRecording)
            .onDisappear { stopListening() }
        }
    }

    private var recordRow: some View {
        HStack(spacing: 14) {
            Button {
                if recorder.isRecording {
                    recorder.stop()
                } else {
                    stopListening()
                    fileURL = nil
                    // Nothing may play into the microphone.
                    clips.stop()
                    Task { await recorder.start() }
                }
            } label: {
                Image(systemName: recorder.isRecording ? "stop.fill" : "mic.fill")
                    .font(.title3)
                    .foregroundStyle(recorder.isRecording ? Theme.onAccent : Theme.primaryText)
                    .frame(width: 56, height: 56)
                    .background(Circle().fill(recorder.isRecording ? Theme.accent : Theme.separator))
            }
            .buttonStyle(.plain)
            .disabled(store.isWorking) // a new recording would run on after the sheet closes
            .accessibilityLabel(recorder.isRecording ? "Stop recording" : "Record")
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(hint).font(.caption).foregroundStyle(Theme.secondaryText)
                ProgressView(value: min(1, (recorder.isRecording ? recorder.elapsed : recorder.recordedSeconds) / CustomVoice.maxSeconds))
                    .tint(recorder.isRecording && recorder.elapsed < CustomVoice.minSeconds ? Theme.warning : Theme.accent)
            }
        }
        .padding(.vertical, 4)
    }

    private var title: String {
        let seconds = Int(recorder.isRecording ? recorder.elapsed : recorder.recordedSeconds)
        let time = String(format: "0:%02d", min(seconds, 59))
        if recorder.isRecording { return "Recording  \(time)" }
        if recorder.recordedURL != nil { return "Recorded  \(time)" }
        return "Tap to record"
    }

    private var hint: String {
        if recorder.isRecording { return CustomVoice.recordingHint(seconds: recorder.elapsed) }
        if recorder.recordedURL != nil {
            return longEnough ? "Tap Record to redo" : "Too short, \(Int(CustomVoice.minSeconds)) seconds minimum"
        }
        return "20 to 30 seconds"
    }

    private var listenRow: some View {
        Button {
            listening ? stopListening() : listen()
        } label: {
            Label(listening ? "Stop" : "Listen to the recording", systemImage: listening ? "stop.fill" : "play.fill")
        }
    }

    private func listen() {
        guard let url = source else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let player = try? AVAudioPlayer(data: data) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
        self.player = player
        listening = true
        let length = player.duration
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64((length + 0.2) * 1_000_000_000))
            if self.player === player { listening = false }
        }
    }

    private func stopListening() {
        player?.stop()
        player = nil
        listening = false
    }

    private func make() async {
        guard let url = source else { return }
        stopListening()
        let isRecording = fileURL == nil
        if let voice = await store.add(name: name, audio: url, deleteSource: isRecording) {
            let best = controller.bestModelForYourVoice()
            let model = store.model(for: voice, preferring: best)
            settings.selectBuiltIn(model, voice: voice.id)
            dismiss()
        }
    }
}
