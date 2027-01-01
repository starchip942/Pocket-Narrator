import GameController
import StoreKit
import SwiftUI
import TTSCore
import UniformTypeIdentifiers

/// The main screen: a text box with a character counter, then the status line, the voice and the play button.
struct HomeView: View {
    @Environment(GenerationController.self) private var controller
    @Environment(AppSettings.self) private var settings
    @Environment(ImportStore.self) private var imports
    @Environment(CustomVoiceStore.self) private var customVoices
    @Environment(\.requestReview) private var requestReview
    @Environment(ClipPlayer.self) private var clips
    @Environment(LibraryStore.self) private var library
    @Environment(ProStore.self) private var pro
    @State private var text = ""
    @State private var importing = false
    @State private var importError: String?
    /// A picked file is being opened (a big PDF takes a while).
    @State private var opening = false
    @State private var choosingVoice = false
    @FocusState private var editorFocused: Bool
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// A Magic Keyboard or another hardware keyboard is connected.
    @State private var hasHardwareKeyboard = GCKeyboard.coalesced != nil
    @State private var draftLoaded = false
    @State private var undoable = UndoableText()

    private var trimmedIsEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    textBox
                    status
                    HStack(spacing: 12) {
                        voiceButton
                        playButton
                    }
                    if !trimmedIsEmpty { queueButton }
                    queueCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { StarfieldView().ignoresSafeArea() }
            .navigationTitle("Create")
            .inlineTitle()
            .toolbar { toolbar }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .pdf, .rtf]) { importFile($0) }
            .alert("Couldn't open file", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
            .sheet(isPresented: $choosingVoice) {
                VoicePickerSheet()
                    // Half height shows almost no voices on iPad.
                    .presentationDetents(sizeClass == .regular ? [.large] : [.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in hasHardwareKeyboard = true }
            .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect)) { _ in
                hasHardwareKeyboard = GCKeyboard.coalesced != nil
            }
            .onChange(of: [editorFocused, hasHardwareKeyboard]) {
                if editorFocused, Platform.isPad { undoable.showShortcuts(!hasHardwareKeyboard) }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: canStop)
            .onChange(of: controller.wantsReview) { _, wants in
                guard wants else { return }
                controller.wantsReview = false
                // A moment after the reading ends, so it doesn't interrupt. Apple decides whether it shows.
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    requestReview()
                }
            }
            .onAppear {
                guard !draftLoaded else { return }
                draftLoaded = true
                if text.isEmpty { text = Draft.load() }
                if StoreDemo.startsTyping { editorFocused = true }
            }
            .onChange(of: text) { _, new in
                if !new.isEmpty { settings.offersExample = false }
            }
            .task(id: text) {
                // Save shortly after typing stops, so the text is still here next time.
                guard draftLoaded else { return }
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled else { return }
                await Draft.save(text)
            }
            // If this screen goes away within that moment, that would lose the last words.
            .onDisappear {
                guard draftLoaded else { return }
                let last = text
                Task { await Draft.save(last) }
            }
        }
    }

    // MARK: Text box

    /// The most characters the selected voice takes right now (nil: no limit). Imported models are Pro only.
    private var characterLimit: Int? {
        settings.selectedImportID == nil ? controller.accessPolicy().characterLimit(for: settings.selectedModel) : nil
    }

    private var textBox: some View {
        let count = text.count
        // No limit for a text an ad was watched for.
        let limit = characterLimit.flatMap { count > $0 && controller.hasLongTextPass(for: text) ? nil : $0 }
        let over = limit.map { count > $0 } ?? false
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.sheet, style: .continuous)

        return VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .focused($editorFocused)
                    .font(.body)
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 11)
                    .padding(.top, 6)
                    .accessibilityLabel("Text to read")
                    .background { undoable.finder }
                if text.isEmpty { placeholder }
            }
            // iPad has the room for a page of text.
            .containerRelativeFrame(.vertical) { height, _ in
                sizeClass == .regular ? min(max(height * 0.62, 180), 900) : min(max(height * 0.42, 180), 460)
            }

            Rectangle().fill(Theme.separator).frame(height: 0.5)

            HStack {
                Group {
                    if let limit {
                        Text("\(count.formatted()) / \(limit.formatted())")
                    } else {
                        Text(count == 1 ? "1 character" : "\(count.formatted()) characters")
                    }
                }
                .foregroundStyle(over ? Theme.warning : Theme.secondaryText)
                .accessibilityLabel(limit.map { "\(count) of \($0) characters" } ?? "\(count) characters")
                Spacer()
                if !text.isEmpty, settings.selectedImportID == nil,
                   let estimate = controller.estimate(for: text, model: settings.selectedModel) {
                    Text("Ready in \(estimate.prefix(1).lowercased() + estimate.dropFirst())").foregroundStyle(Theme.secondaryText)
                }
            }
            .font(.footnote)
            .monospacedDigit()
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Theme.surface, in: shape)
        .overlay {
            shape.strokeBorder(editorFocused ? Theme.accent.opacity(0.45) : Theme.separator, lineWidth: 1)
        }
        .animation(.easeOut(duration: 0.15), value: editorFocused)
    }

    /// Over the empty text box: what to do, and the first time the app is open, a short text to try the voices with.
    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Type or paste text, or import a file.")
                .foregroundStyle(Theme.secondaryText)
                .allowsHitTesting(false)
            if settings.offersExample, !editorFocused {
                Button("Try an example") { text = Self.example }
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
            }
        }
        .font(.body)
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    private static let example = "The fog lifted slowly as the first boats slipped out past the old lighthouse. Somewhere in town, a bakery opened its doors, and the smell of warm bread drifted down to the water. Mara pulled her coat tighter and started walking toward the cliffs."

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .leadingBar) {
            if !text.isEmpty {
                Button("Clear") { replaceText(with: "") }
            }
        }
        ToolbarItemGroup(placement: .trailingBar) {
            Button { importing = true } label: {
                if opening { ProgressView() } else { Image(systemName: "square.and.arrow.down") }
            }
                .disabled(opening)
                .keyboardShortcut("o", modifiers: .command)
                .accessibilityLabel("Import a text, PDF or RTF file")
            ProDiamondButton(opensAtLaunch: StoreDemo.showsPro)
        }
        // iPad's keyboard has its own key for this, and with a Magic Keyboard this would be a bar over the tab bar.
        if !Platform.isPad {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { editorFocused = false }
            }
        }
    }

    // MARK: Voice and play

    /// What the voice button shows: (voice, model, is Pro).
    private var currentVoice: (voice: String, model: String, pro: Bool) {
        if let item = imports.item(id: settings.selectedImportID) {
            let speaker = Int(settings.importVoice(for: item.id) ?? "0") ?? 0
            return (item.speakers > 1 ? "Speaker \(speaker + 1)" : item.name, item.kind == .piper ? "Imported Piper voice" : item.name, true)
        }
        let model = settings.selectedModel
        let voiceID = settings.voice(for: model) ?? VoiceCatalog.defaultVoice(for: model)
        let name = VoiceCatalog.voices(for: model).first { $0.id == voiceID }?.name
            ?? customVoices.voices.first { $0.id == voiceID }?.name ?? voiceID
        return (name, model.displayName, model.tier == .pro)
    }

    private var voiceButton: some View {
        let current = currentVoice
        let voiceName = current.voice
        return Button {
            choosingVoice = true
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(voiceName).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.primaryText)
                    HStack(spacing: 6) {
                        Text(current.model)
                        if current.pro { ProBadge() }
                    }
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondaryText)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Theme.separator, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Voice: \(voiceName), \(current.model)")
        .accessibilityHint("Choose a voice")
    }

    /// Something is being made, or the finished reading is playing: the button stops it.
    private var canStop: Bool { controller.isBusy || clips.playingURL != nil }

    private var playButton: some View {
        Button {
            editorFocused = false
            if controller.isBusy {
                controller.stop(keepQueued: true) // a queued text isn't in the box any more, so it mustn't get lost
            } else if clips.playingURL != nil {
                clips.stop()
            } else {
                controller.speak(text)
            }
        } label: {
            Image(systemName: canStop ? "stop.fill" : "play.fill")
                .font(.title3)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.primary)
        .keyboardShortcut(.return, modifiers: .command)
        .frame(width: 88)
        .disabled(trimmedIsEmpty && !canStop)
        .accessibilityLabel(canStop ? "Stop" : "Play")
        .accessibilityIdentifier("playButton")
    }

    // MARK: Queue (Pro)

    /// Adds this text, with the voice chosen now, to the queue and clears the box for the next one.
    private var queueButton: some View {
        Button {
            editorFocused = false
            if controller.enqueue(text) { text = "" }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "text.badge.plus")
                Text("Add to Queue")
                if !pro.ownsPro { ProBadge() }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.primaryText)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Theme.separator, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Reads it after what's already playing or queued, into your Library")
    }

    @ViewBuilder private var queueCard: some View {
        let queue = controller.queue
        if !queue.waiting.isEmpty || controller.runningQueueItem != nil {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(queue.isPaused ? "Queue, paused" : "Up next").font(.headline)
                    Spacer()
                    if queue.isPaused, !queue.waiting.isEmpty {
                        Button("Resume") { controller.resumeQueue() }
                    }
                    Button("Clear", role: .destructive) { queue.clear() }
                        .disabled(queue.waiting.isEmpty)
                }
                .font(.subheadline)
                if let running = controller.runningQueueItem {
                    queueRow(title: running.title, detail: "Making now · \(running.voiceLabel)",
                             action: ("stop.circle.fill", "Stop this one")) { controller.skipCurrentQueued() }
                }
                ForEach(queue.waiting) { item in
                    queueRow(title: item.title, detail: item.voiceLabel,
                             action: ("minus.circle.fill", "Remove from queue")) { queue.remove(item.id) }
                }
                Text("Each one is saved to your Library when it's done.")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }
            .padding(14)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.sheet, style: .continuous))
        }
    }

    /// One queued text with a clear button: remove it, or stop it if it's being made now.
    private func queueRow(title: String, detail: String, action: (symbol: String, label: String),
                          perform: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button(action: perform) {
                Label(action.label, systemImage: action.symbol)
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .foregroundStyle(Theme.warning)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("\(action.label): \(title)")
        }
        .contextMenu {
            Button(action.label, systemImage: action.symbol, action: perform)
        }
    }

    // MARK: Status line

    @ViewBuilder private var status: some View {
        switch controller.phase {
        case .idle:
            EmptyView()
        case .loadingModel(let progress, let label):
            VStack(alignment: .leading, spacing: 6) {
                Text(label).statusStyle()
                ProgressView(value: progress)
            }
        case .generating(let done, let total):
            VStack(alignment: .leading, spacing: 6) {
                Text("Making the audio, part \(min(done + 1, total)) of \(total)").statusStyle()
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                if controller.needsAppOpen {
                    Text("Keep the app open until it's saved.").statusStyle()
                }
            }
        case .finished(let record):
            let length = GenerationRecord.formatDuration(record.durationSeconds)
            // Something else may be playing (a sample, another recording), and this one may be deleted since.
            let playing = clips.playingURL == library.fileURL(for: record)
            if library.index.records.contains(where: { $0.id == record.id }) {
            HStack {
                if playing {
                    Text("Playing. Saved to Library, \(length)")
                } else {
                    Text("Saved to Library, \(length)")
                }
                Spacer()
                if playing {
                    Button { clips.togglePause() } label: {
                        Image(systemName: clips.isPaused ? "play.fill" : "pause.fill")
                            .contentTransition(.symbolEffect(.replace))
                            .frame(minWidth: 44, minHeight: 28)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(clips.isPaused ? "Resume" : "Pause")
                }
            }
            .statusStyle()
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(Theme.warning)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Import

    /// Clear and import go through the text box itself, so the system's undo gesture brings the old text back.
    private func replaceText(with new: String) {
        // Nothing to bring back: don't open the keyboard for it.
        text = text.isEmpty ? new : undoable.replaceAll(with: new) ?? new
    }

    /// Off the main thread, so the app doesn't freeze meanwhile. The text box changes only if there's text to show.
    private func importFile(_ result: Result<URL, Error>) {
        let url: URL
        switch result {
        case .success(let picked): url = picked
        case .failure(let error): importError = error.localizedDescription; return
        }
        opening = true
        Task {
            defer { opening = false }
            do {
                replaceText(with: try await Task.detached(priority: .userInitiated) { try TextFile.read(url) }.value)
            } catch {
                importError = error.localizedDescription
            }
        }
    }
}

private extension View {
    func statusStyle() -> some View {
        font(.footnote).monospacedDigit().foregroundStyle(Theme.secondaryText)
    }
}
