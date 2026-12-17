import Foundation
import Observation
import TTSCore
#if os(iOS)
import UIKit
#endif

/// Runs a speech job: checks access, loads the right engine (one at a time), splits the text,
/// generates chunk by chunk, plays each chunk as soon as it's ready and saves everything to the Library (spec §5).
@MainActor
@Observable
final class GenerationController {
    enum Phase: Equatable {
        case idle
        case loadingModel(progress: Double, status: String)
        case generating(done: Int, total: Int)
        case finished(GenerationRecord)
        case failed(message: String)
    }

    /// Why a job couldn't start; the UI turns these into the right sheet/button.
    enum Blocker: Equatable {
        case needsPro(ModelID)
        case trialTextTooLong(limit: Int)
        /// Free voice without Pro, text over the free limit.
        case freeTextTooLong(limit: Int)
        case needsDownload(ModelID)
        case notSupportedOnDevice(ModelID)
        case notInThisBuild(ModelID)
        /// Imported models and your own voices are Pro only (no ad tries).
        case importNeedsPro(String)
        case importUnavailable(String)
        /// Queueing texts is part of Pro.
        case queueNeedsPro
    }

    private(set) var phase: Phase = .idle
    private(set) var isPlaying = false { didSet { syncNowPlaying() } }
    var blocker: Blocker?

    private let settings: AppSettings
    private let models: ModelStore
    private let pro: ProStore
    private let library: LibraryStore
    private let imports: ImportStore
    /// Plays the finished reading when "play while it's being made" is off.
    private let clips: ClipPlayer
    private let player = SpeechPlayer()
    private var engine: SpeechEngine?
    private var job: Task<Void, Never>?
    private var lowMemory = false
    #if os(iOS)
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    #endif

    /// How many chunks may wait in the speaker queue before generation pauses (keeps RAM flat while playing).
    private let maxQueuedChunks = 8

    init(settings: AppSettings, models: ModelStore, pro: ProStore, library: LibraryStore, imports: ImportStore,
         clips: ClipPlayer) {
        self.clips = clips
        self.settings = settings
        self.models = models
        self.pro = pro
        self.library = library
        self.imports = imports
        player.onInterruption = { [weak self] paused in self?.isPaused = paused }
        #if os(iOS)
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleMemoryWarning() }
        }
        #endif
    }

    var isBusy: Bool {
        switch phase {
        case .loadingModel, .generating: return true
        default: return isPlaying
        }
    }

    private(set) var isPaused = false { didSet { syncNowPlaying() } }
    /// What the lock screen shows for the current reading.
    @ObservationIgnored private var nowPlayingTitle = ""
    @ObservationIgnored private var nowPlayingVoice = ""
    /// Long "save only" readings that continue after the app is left (iOS 26+).
    @ObservationIgnored private let backgroundJob = BackgroundJob()
    /// True while the current job is a save-only one running without a system background job (older iOS):
    /// the Speak screen asks the person to keep the app open.
    private(set) var needsAppOpen = false
    /// Set once, after the 3rd finished reading; the Speak screen then asks for an App Store rating.
    var wantsReview = false
    /// Pro: texts waiting their turn (saved to the Library one after another).
    let queue = ReadingQueue()
    /// The queued text being read right now, if any.
    private(set) var runningQueueItem: ReadingQueue.Item?

    private func syncNowPlaying() {
        if isPlaying {
            NowPlaying.shared.show(owner: self, title: nowPlayingTitle, artist: nowPlayingVoice, isPlaying: !isPaused,
                                   toggle: { [weak self] in self?.togglePause() },
                                   stop: { [weak self] in self?.stop() })
        } else {
            NowPlaying.shared.clear(owner: self)
        }
    }

    func estimate(for text: String, model: ModelID) -> String? {
        guard !text.isEmpty else { return nil }
        let seconds = SpeedEstimator(charactersPerSecond: settings.charactersPerSecond(for: model))
            .secondsToGenerate(characterCount: text.count)
        return SpeedEstimator.friendly(seconds: seconds)
    }

    func accessPolicy() -> AccessPolicy {
        #if os(iOS)
        // Capped here too, so the count in memory can never be more than what could be stored.
        AccessPolicy(ownsPro: pro.ownsPro,
                     trialCredits: settings.trialCredits.mapValues { min(max($0, 0), AppSettings.maxStoredCredits) })
        #else
        AccessPolicy(ownsPro: pro.ownsPro) // no ads on Mac, so no ad tries
        #endif
    }

    // MARK: - Engine

    /// Load the selected model at launch so the first tap is instant (free model only; Pro loads on demand).
    /// Runs quietly: the UI stays usable while Kokoro loads in the background.
    func warmUpIfNeeded() async {
        await models.waitForPacks() // Kokoro comes in an asset pack; find it first
        guard engine == nil, warmUpTask == nil, case .idle = phase, settings.selectedModel == .kokoro,
              settings.selectedImportID == nil,
              let variant = models.variantToRun(.kokoro) else { return }
        let task = Task { await prepare(variant, showProgress: false) }
        warmUpTask = task
        _ = await task.value
        warmUpTask = nil
    }

    private var warmUpTask: Task<Bool, Never>?

    /// `showProgress: false` loads without touching `phase` (used by the launch warm-up).
    @discardableResult
    func prepare(_ variant: ModelVariant, showProgress: Bool = true) async -> Bool {
        if let engine, engine.loadedVariant == variant, engine.isLoaded { return true }
        guard let directory = models.directory(for: variant) else {
            if showProgress { phase = .failed(message: EngineError.missingFiles.localizedDescription) }
            return false
        }
        return await load(variant, from: directory, engineID: variant.model.rawValue, name: variant.model.displayName,
                          showProgress: showProgress) { EngineRegistry.makeEngine(for: variant.model) }
    }

    /// An imported model gets a stand-in variant, unique per import, so the engine knows when to reload.
    static func variant(for item: ImportedModel) -> ModelVariant {
        ModelVariant(model: item.kind == .zonos3 ? .zonos3Mini : .kokoro, precision: .int8, downloadBytes: item.bytes,
                     ramBytes: item.bytes * 2, source: .bundled(folderName: "import-\(item.id)"))
    }

    private func prepareImported(_ item: ImportedModel) async -> Bool {
        let variant = Self.variant(for: item)
        if let engine, engine.loadedVariant == variant, engine.isLoaded { return true }
        let engineID = item.kind == .piper ? "piper" : ModelID.zonos3Mini.rawValue
        return await load(variant, from: imports.directory(for: item), engineID: engineID, name: item.name,
                          showProgress: true) { EngineRegistry.makeEngine(for: item.kind) }
    }

    private func load(_ variant: ModelVariant, from directory: URL, engineID: String, name: String, showProgress: Bool,
                      make: () -> SpeechEngine?) async -> Bool {
        // One model in memory at a time (spec §4): drop the old engine before loading the next.
        if engine?.engineID != engineID {
            engine?.unload()
            engine = nil
        }
        guard let next = engine ?? make() else {
            if showProgress { phase = .failed(message: "\(name) isn't included in this build yet.") }
            return false
        }
        engine = next
        let label = "Loading \(name)…"
        if showProgress { phase = .loadingModel(progress: 0, status: label) }
        do {
            // The engines' own status strings are technical; show one plain label instead.
            try await next.load(variant, from: directory) { fraction, _ in
                Task { @MainActor in
                    guard case .loadingModel = self.phase else { return }
                    self.phase = .loadingModel(progress: fraction, status: label)
                }
            }
            if showProgress { phase = .idle }
            return true
        } catch {
            next.unload()
            if showProgress { phase = .failed(message: "Couldn't load \(name): \(error.localizedDescription)") }
            return false
        }
    }

    private func handleMemoryWarning() {
        lowMemory = true
        // If nothing is running, free the model now; it reloads on the next Speak.
        if !isBusy {
            engine?.unload()
            engine = nil
        }
    }

    // MARK: - Queue (Pro)

    /// Adds the text with the voice selected now. Returns false (and shows why) if it can't be queued.
    @discardableResult
    func enqueue(_ text: String) -> Bool {
        guard pro.ownsPro else { blocker = .queueNeedsPro; return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let item: ReadingQueue.Item
        if let imported = imports.item(id: settings.selectedImportID) {
            item = ReadingQueue.Item(text: trimmed, title: GenerationRecord.makeTitle(from: trimmed), model: .kokoro,
                                     voice: nil, importID: imported.id, voiceLabel: imported.name)
        } else {
            let model = settings.selectedModel
            if let reason = blockerFor(text: trimmed, model: model) { blocker = reason; return false }
            let voice = settings.voice(for: model) ?? VoiceCatalog.defaultVoice(for: model)
            let name = Self.voiceName(voice, model: model)
            item = ReadingQueue.Item(text: trimmed, title: GenerationRecord.makeTitle(from: trimmed), model: model,
                                     voice: voice, importID: nil, voiceLabel: "\(name), \(model.displayName)")
        }
        queue.add(item)
        queue.isPaused = false
        startNextQueuedIfIdle()
        return true
    }

    /// Stops only the queued text being read now; the queue carries on with the next one.
    func skipCurrentQueued() {
        guard runningQueueItem != nil else { return }
        runningQueueItem = nil
        job?.cancel()
        player.stop()
        isPlaying = false
        isPaused = false
        if case .generating = phase { phase = .idle }
        if case .loadingModel = phase { phase = .idle }
        endBackgroundTask()
        // The cancelled job calls queuedJobEnded(), which starts the next one.
    }

    func resumeQueue() {
        queue.isPaused = false
        startNextQueuedIfIdle()
    }

    /// Starts the next queued text once nothing else is running (called when a reading or playback ends).
    func startNextQueuedIfIdle() {
        guard !queue.isPaused, !isBusy, pro.ownsPro, let item = queue.startNext() else { return }
        runningQueueItem = item
        let previous = job
        job = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            if let importID = item.importID {
                if let imported = self.imports.item(id: importID), EngineRegistry.canRunImports(of: imported.kind) {
                    await self.runImported(text: item.text, item: imported, play: false, playWhenDone: false)
                }
            } else {
                await self.run(text: item.text, model: item.model, voiceOverride: item.voice, play: false,
                               playWhenDone: false)
            }
            self.queuedJobEnded()
        }
    }

    private func queuedJobEnded() {
        let failed: Bool = { if case .failed = phase { return true }; return false }()
        runningQueueItem = nil
        queue.finishRunning()
        if failed { queue.isPaused = true } // let the person see what went wrong
        startNextQueuedIfIdle()
    }

    /// A voice's display name: built-in voices from the catalog, your own voices by the name you gave them.
    static func voiceName(_ id: String, model: ModelID) -> String {
        if let preset = VoiceCatalog.voices(for: model).first(where: { $0.id == id }) { return preset.name }
        if id.hasPrefix(CustomVoice.idPrefix),
           let mine = CustomVoiceLibrary.load(from: AppPaths.customVoices).voices.first(where: { $0.id == id }) {
            return mine.name
        }
        return id
    }

    // MARK: - Speak

    /// Checks everything that could stop a job before starting it. Returns the blocker, if any.
    func blockerFor(text: String, model: ModelID) -> Blocker? {
        guard EngineRegistry.isIncluded(model) else { return .notInThisBuild(model) }
        switch accessPolicy().decision(for: model, characterCount: text.count) {
        case .locked: return .needsPro(model)
        case .trialTextTooLong(let limit): return .trialTextTooLong(limit: limit)
        case .freeTextTooLong(let limit): return .freeTextTooLong(limit: limit)
        case .allowed, .trial: break
        }
        if models.variantToRun(model) == nil {
            let anyRunnable = ModelCatalog.variants(for: model).contains { models.device.verdict(for: $0, alreadyInstalled: true).isOK }
            return anyRunnable ? .needsDownload(model) : .notSupportedOnDevice(model)
        }
        return nil
    }

    func speak(_ text: String) {
        guard !isBusy else { return }
        if let item = imports.item(id: settings.selectedImportID) {
            speakImported(text, item: item)
            return
        }
        let model = settings.selectedModel
        if let reason = blockerFor(text: text, model: model) {
            blocker = reason
            return
        }
        isPaused = false
        // A stopped job may still be inside a blocking engine call; engines aren't thread-safe,
        // so the new job waits for the old one to return before touching the engine.
        let previous = job
        job = Task { [weak self] in
            await previous?.value
            await self?.run(text: text, model: model)
            self?.startNextQueuedIfIdle()
        }
    }

    private func speakImported(_ text: String, item: ImportedModel) {
        guard pro.ownsPro else { blocker = .importNeedsPro(item.name); return }
        guard EngineRegistry.canRunImports(of: item.kind) else { blocker = .importUnavailable(item.name); return }
        isPaused = false
        let previous = job
        job = Task { [weak self] in
            await previous?.value
            await self?.runImported(text: text, item: item)
        }
    }

    private func runImported(text: String, item: ImportedModel, play: Bool? = nil, playWhenDone: Bool = true) async {
        await pro.refreshEntitlement()
        guard pro.ownsPro else { blocker = .importNeedsPro(item.name); return }
        _ = await warmUpTask?.value
        guard await prepareImported(item), let engine = self.engine, !Task.isCancelled else { return }
        // Piper voices borrow Kokoro's word guesser for words their word list lacks.
        WordGuesser.shared.setKokoroDirectory(KokoroEngine.wordGuesserDirectory(models: models))
        let voice = settings.importVoice(for: item.id) ?? engine.defaultVoiceID
        let label = engine.voices.first { $0.id == voice }?.name ?? item.name
        await generate(text: text, engine: engine, voice: voice, voiceLabel: label,
                       variant: Self.variant(for: item), importedName: item.name, speedKey: nil, play: play,
                       playWhenDone: playWhenDone)
    }

    /// ZONOS3-Mini is downloaded and in this build, so a voice print can be made now.
    var canMakeVoicePrint: Bool {
        EngineRegistry.isIncluded(.zonos3Mini) && models.variantToRun(.zonos3Mini) != nil && !isBusy
    }

    /// Which model a new "Your voice" should use: VoxCPM2 copies a voice most closely (docs/VOICE-CLONING.md), so it's
    /// the choice wherever it fits in memory; otherwise ZONOS3-Mini.
    func bestModelForYourVoice() -> ModelID {
        if EngineRegistry.isIncluded(.voxcpm2), let variant = models.variantToShow(.voxcpm2),
           models.memoryFit(for: variant) != .tooLarge {
            return .voxcpm2
        }
        return EngineRegistry.isIncluded(.zonos3Mini) ? .zonos3Mini : .voxcpm2
    }

    /// A voice print for "Your voices": loads ZONOS3-Mini (if needed) and reads the recording.
    /// Waits for any running job, since engines aren't thread-safe.
    func makeVoicePrint(pcm44100: [Float]) async throws -> [Float] {
        guard pro.ownsPro else { throw VoicePrintError.needsPro }
        guard EngineRegistry.isIncluded(.zonos3Mini) else { throw VoicePrintError.notInThisBuild }
        guard let variant = models.variantToRun(.zonos3Mini) else { throw VoicePrintError.needsDownload }
        guard !isBusy else { throw VoicePrintError.busy }
        // Runs as the current job, so a Play tapped meanwhile waits for it.
        let previous = job
        let work = Task { () async throws -> [Float] in
            await previous?.value
            _ = await self.warmUpTask?.value
            guard await self.prepare(variant) else { throw VoicePrintError.couldNotLoad }
            #if canImport(Zonos3Core)
            guard let zonos = self.engine as? Zonos3Engine else { throw VoicePrintError.couldNotLoad }
            return try await Task.detached(priority: .userInitiated) {
                try zonos.embedSpeaker(pcm44100: pcm44100)
            }.value
            #else
            throw VoicePrintError.notInThisBuild
            #endif
        }
        job = Task { _ = try? await work.value }
        return try await work.value
    }

    enum VoicePrintError: LocalizedError {
        case needsPro, notInThisBuild, needsDownload, couldNotLoad, busy
        var errorDescription: String? {
            switch self {
            case .busy: return "Wait for the current reading to finish, or stop it."
            case .needsPro: return "Your own voices are part of Pro."
            case .notInThisBuild: return "ZONOS3-Mini isn't included in this version of the app."
            case .needsDownload: return "Download ZONOS3-Mini in Voices first. Your voice is made with it."
            case .couldNotLoad: return "ZONOS3-Mini couldn't be loaded. Try again after closing other apps."
            }
        }
    }

    func stop() {
        if !queue.waiting.isEmpty || runningQueueItem != nil { queue.isPaused = true }
        runningQueueItem = nil
        job?.cancel() // keep the handle: the next job waits for it to finish
        player.stop()
        isPlaying = false
        isPaused = false
        if case .generating = phase { phase = .idle }
        if case .loadingModel = phase { phase = .idle }
        endBackgroundTask()
    }

    func togglePause() {
        if isPaused { player.resume() } else { player.pause() }
        isPaused.toggle()
    }

    private func run(text: String, model: ModelID, voiceOverride: String? = nil, play: Bool? = nil,
                     playWhenDone: Bool = true) async {
        guard let variant = models.variantToRun(model) else { return }

        // Pro access is re-checked right before loading (spec §7: never trust a local flag alone).
        if model.tier == .pro {
            await pro.refreshEntitlement()
            switch accessPolicy().decision(for: model, characterCount: text.count) {
            case .allowed, .trial: break
            case .locked: blocker = .needsPro(model); return
            case .trialTextTooLong(let limit): blocker = .trialTextTooLong(limit: limit); return
            case .freeTextTooLong(let limit): blocker = .freeTextTooLong(limit: limit); return
            }
        }

        _ = await warmUpTask?.value // never load the same model twice at once
        guard await prepare(variant), let engine = self.engine, !Task.isCancelled else { return }

        // An ad try is used only once the model has actually loaded (a failed load doesn't waste it).
        if model.tier == .pro, !pro.ownsPro {
            var policy = accessPolicy()
            guard policy.consumeCredit(for: model) else { blocker = .needsPro(model); return }
            settings.trialCredits = policy.trialCredits
        }

        // A saved voice that no longer exists (renamed preset, deleted custom voice) falls back to the default.
        var voice = voiceOverride ?? settings.voice(for: model) ?? VoiceCatalog.defaultVoice(for: model)
        if !VoiceCatalog.voices(for: model).contains(where: { $0.id == voice }), !voice.hasPrefix(CustomVoice.idPrefix) {
            voice = VoiceCatalog.defaultVoice(for: model)
        }
        settings.noteUsed(model, voice)
        let label = VoiceCatalog.voices(for: model).first { $0.id == voice }?.name
            ?? engine.voices.first { $0.id == voice }?.name ?? voice
        await generate(text: text, engine: engine, voice: voice, voiceLabel: label, variant: variant,
                       importedName: nil, speedKey: model, play: play, playWhenDone: playWhenDone)
    }

    /// Splits the text, generates chunk by chunk, plays and saves. Shared by built-in and imported models.
    /// `voiceLabel` is what the Library shows for the voice. `speedKey`: where to record the measured speed.
    private func generate(text: String, engine: SpeechEngine, voice: String, voiceLabel: String,
                          variant: ModelVariant, importedName: String?, speedKey: ModelID?, play: Bool? = nil,
                          playWhenDone: Bool = true) async {
        let model = variant.model
        let maxChars = lowMemory ? max(60, engine.maxChunkCharacters / 2) : engine.maxChunkCharacters
        // Numbers, money, times and short forms become words first ("$5" → "five dollars"); the Library keeps the original.
        // Busy from here on, so a second tap can't start another job while the text is prepared
        // (Piper voices may learn new words first, which takes a moment).
        phase = .loadingModel(progress: 1, status: "Getting ready…")
        let prepared = await engine.prepareText(TextNormalizer.normalize(text))
        let chunks = TextChunker(maxCharacters: maxChars).chunks(for: prepared)
        guard !chunks.isEmpty, !Task.isCancelled else { phase = .idle; return }

        let sampleRate = engine.sampleRate
        let speed = Float(settings.speed)
        let playing = play ?? settings.playWhileGenerating
        let fileName = "\(UUID().uuidString).caf"
        let fileURL = AppPaths.generations.appendingPathComponent(fileName)
        // Built-in voices are stored by ID (the Library looks up their names); others by name.
        let storedVoice = VoiceCatalog.voices(for: model).contains { $0.id == voice } && importedName == nil ? voice : voiceLabel
        var record = GenerationRecord(model: model, voice: storedVoice, precision: variant.precision, fileName: fileName,
                                      characterCount: text.count, durationSeconds: 0,
                                      title: GenerationRecord.makeTitle(from: text), isComplete: false,
                                      importedName: importedName)

        nowPlayingTitle = record.title
        nowPlayingVoice = voiceLabel
        let writer: GenerationFileWriter
        do {
            writer = try GenerationFileWriter(url: fileURL, sampleRate: sampleRate)
            if playing {
                try player.start(sampleRate: sampleRate) { [weak self] in
                    self?.isPlaying = false
                    self?.endBackgroundTask()
                    self?.startNextQueuedIfIdle()
                }
                isPlaying = true
            }
        } catch {
            phase = .failed(message: "Couldn't start audio: \(error.localizedDescription)")
            return
        }
        isPaused = false
        if !playing, backgroundJob.start(title: record.title, totalParts: chunks.count, onExpire: { [weak self] in self?.stop() }) {
            needsAppOpen = false
        } else {
            needsAppOpen = !playing && !Platform.isMac
            beginBackgroundTask()
        }
        phase = .generating(done: 0, total: chunks.count)

        var generatedCharacters = 0
        var generationSeconds = 0.0

        func saveRecord(complete: Bool) {
            record.durationSeconds = AudioMath.durationSeconds(sampleCount: writer.framesWritten, sampleRate: sampleRate)
            record.isComplete = complete
            if writer.framesWritten > 0 { library.save(record) }
        }

        for chunk in chunks {
            if Task.isCancelled { saveRecord(complete: false); return }

            // Back-pressure while playing: don't let unplayed audio pile up in memory.
            while playing, player.queuedBufferCount >= maxQueuedChunks {
                if Task.isCancelled { saveRecord(complete: false); return }
                try? await Task.sleep(for: .milliseconds(150))
            }
            if DeviceInfo.isOverheating { try? await Task.sleep(for: .milliseconds(300)) }

            let started = Date()
            let result: Result<[Float], Error> = await Task.detached(priority: .userInitiated) {
                do {
                    return .success(try await Self.synthesizeWithRetry(engine: engine, text: chunk.text, voice: voice, speed: speed))
                } catch {
                    return .failure(error)
                }
            }.value
            if Task.isCancelled { saveRecord(complete: false); return } // Stop tapped mid-chunk
            generationSeconds += Date().timeIntervalSince(started)
            generatedCharacters += chunk.text.count

            switch result {
            case .success(let raw):
                var samples = AudioMath.peakNormalized(raw)
                samples = AudioMath.withEdgeFades(samples, sampleRate: sampleRate)
                samples += AudioMath.pause(sampleRate: sampleRate, endsParagraph: chunk.endsParagraph)
                if playing { player.enqueue(samples) }
                do { try writer.append(samples) } catch {
                    phase = .failed(message: "Couldn't save audio: \(error.localizedDescription)")
                    player.stop(); isPlaying = false; isPaused = false; endBackgroundTask()
                    saveRecord(complete: false)
                    return
                }
            case .failure(let error):
                phase = .failed(message: "Generation failed: \(error.localizedDescription)")
                player.stop(); isPlaying = false; isPaused = false; endBackgroundTask()
                saveRecord(complete: false)
                return
            }
            phase = .generating(done: chunk.index + 1, total: chunks.count)
            backgroundJob.update(done: chunk.index + 1, total: chunks.count)
        }

        if generationSeconds > 0.5, let speedKey {
            settings.recordSpeed(Double(generatedCharacters) / generationSeconds, for: speedKey)
        }
        saveRecord(complete: true)
        phase = .finished(record)
        if !playing, playWhenDone, !Task.isCancelled {
            clips.toggle(library.fileURL(for: record), title: record.title, artist: voiceLabel)
        }
        settings.completedReadings += 1
        if settings.completedReadings == 3 { wantsReview = true }
        backgroundJob.finish(success: true)
        if playing { player.finishScheduling() } else { endBackgroundTask() }
    }

    /// If a chunk fails (e.g. memory pressure), retry it once in smaller pieces before giving up.
    nonisolated private static func synthesizeWithRetry(
        engine: SpeechEngine, text: String, voice: String, speed: Float
    ) async throws -> [Float] {
        do {
            return try await engine.synthesize(text, voice: voice, speed: speed)
        } catch {
            let smaller = TextChunker(maxCharacters: max(40, text.count / 2)).chunks(for: text)
            guard smaller.count > 1 else { throw error }
            var all: [Float] = []
            for piece in smaller {
                all += try await engine.synthesize(piece.text, voice: voice, speed: speed)
            }
            return all
        }
    }

    // MARK: - Background time for "save only" jobs

    /// iPhone/iPad only: a Mac app keeps running when it's in the background.
    private func beginBackgroundTask() {
        #if os(iOS)
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "speech-generation") { [weak self] in
            Task { @MainActor in self?.endBackgroundTask() }
        }
        #endif
    }

    private func endBackgroundTask() {
        needsAppOpen = false
        backgroundJob.finish(success: false) // no-op if the job already finished successfully
        #if os(iOS)
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
        #endif
    }
}
