import CryptoKit
import Foundation
import Observation
import TTSCore
import UIKit

/// Runs a speech job: checks access, loads the right engine (one at a time), splits the text,
/// generates chunk by chunk, saves everything to the Library and then plays it (spec §5).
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
        case freeTextTooLong(text: String, limit: Int)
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
    var blocker: Blocker?

    private let settings: AppSettings
    private let models: ModelStore
    private let pro: ProStore
    private let library: LibraryStore
    private let imports: ImportStore
    /// Plays the finished reading.
    private let clips: ClipPlayer
    private var engine: SpeechEngine?
    private var job: Task<Void, Never>?
    /// iOS warned about memory: the next reading is made in smaller parts.
    private var lowMemory = false
    /// Loads and passes running right now. A stopped reading still finishes its pass, so the engine can't be let go
    /// just because nothing seems to be going on.
    private var engineUses = 0
    @ObservationIgnored private var inBackground = false
    /// Stops the GPU pass that's running and waits for it (set while there is one).
    @ObservationIgnored private var stopGPUPass: (() -> Void)?
    @ObservationIgnored private var passWasInterrupted = false
    /// The reading was stopped, not the queued text removed: the text stays in the queue.
    private var keepStoppedItem = false
    /// The reading being made is over the free limit, opened by an ad.
    @ObservationIgnored private var usesLongTextPass = false

    /// How a job ended, for the queue.
    private enum Ended { case done, stopped, notRun }
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    init(settings: AppSettings, models: ModelStore, pro: ProStore, library: LibraryStore, imports: ImportStore,
         clips: ClipPlayer) {
        self.clips = clips
        self.settings = settings
        self.models = models
        self.pro = pro
        self.library = library
        self.imports = imports
        clips.sessionInUse = { VoiceRecorder.isActive }
        // iOS ends an app that uses the GPU in the background without permission, so a GPU voice stops before that.
        // Posted on the main thread; handled right there, before the app is put away.
        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil
        ) { [weak self] _ in MainActor.assumeIsolated { self?.enteredBackground() } }
        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil
        ) { [weak self] _ in MainActor.assumeIsolated { self?.inBackground = false } }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleMemoryWarning() }
        }
    }

    var isBusy: Bool {
        switch phase {
        case .loadingModel, .generating: return true
        default: return false
        }
    }

    /// Long readings that continue after the app is left (iOS 26+).
    @ObservationIgnored private let backgroundJob = BackgroundJob()
    /// True while the current job runs without a system background job: the Speak screen asks the person to keep
    /// the app open.
    private(set) var needsAppOpen = false
    /// Set once, after the 3rd finished reading; the Speak screen then asks for an App Store rating.
    var wantsReview = false
    /// Pro: texts waiting their turn (saved to the Library one after another).
    let queue = ReadingQueue()
    /// The queued text being read right now, if any.
    private(set) var runningQueueItem: ReadingQueue.Item?

    func estimate(for text: String, model: ModelID) -> String? {
        guard !text.isEmpty else { return nil }
        let seconds = SpeedEstimator(charactersPerSecond: settings.charactersPerSecond(for: model))
            .secondsToGenerate(characterCount: text.count)
        return SpeedEstimator.friendly(seconds: seconds)
    }

    func accessPolicy() -> AccessPolicy {
        // Capped here too, so the count in memory can never be more than what could be stored.
        AccessPolicy(ownsPro: pro.ownsPro,
                     trialCredits: settings.trialCredits.mapValues { min(max($0, 0), AppSettings.maxStoredCredits) },
                     longTextPass: settings.longTextPass)
    }

    // MARK: - Ad for a text over the free limit

    /// The person watched an ad to have this text read whole. Saved at once, so it still counts if the app closes.
    func addLongTextPass(for text: String) { settings.longTextPass = Self.fingerprint(text) }

    /// An ad opened this text and it hasn't been read to the end yet.
    func hasLongTextPass(for text: String) -> Bool {
        settings.longTextPass != nil && settings.longTextPass == Self.fingerprint(text)
    }

    private static func fingerprint(_ text: String) -> String {
        sha256(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func sha256(_ string: String) -> String {
        SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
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
        if item.kind == .piper, item.lexiconFile == nil {
            do { try await imports.ensureLexicon() } catch {
                if !Task.isCancelled { phase = .failed(message: "Couldn't get the English word list this voice reads with. Check your connection and try again.") }
                return false
            }
        }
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
        // Another quality of the same model: let go of the old one before looking at how much memory is free.
        if let engine, engine.isLoaded, engine.loadedVariant != variant { engine.unload() }
        guard let next = engine ?? make() else {
            if showProgress { phase = .failed(message: "\(name) isn't included in this build yet.") }
            return false
        }
        engine = next
        let label = "Loading \(name)…"
        if showProgress, !Task.isCancelled { phase = .loadingModel(progress: 0, status: label) }
        do {
            if next.usesGPU { await waitForForeground() }
            // Without room for the weights iOS would close the app halfway. The old model's memory may take a moment to free.
            if variant.model.tier == .pro, !DeviceInfo.current().hasMemoryToLoadNow(variant) {
                for _ in 0..<6 where !DeviceInfo.current().hasMemoryToLoadNow(variant) { try await Task.sleep(for: .milliseconds(500)) }
                if !DeviceInfo.current().hasMemoryToLoadNow(variant) { throw EngineError.notEnoughMemory }
            }
            engineUses += 1
            defer { engineUses -= 1 }
            // The engines' own status strings are technical; show one plain label instead.
            try await next.load(variant, from: directory) { fraction, _ in
                Task { @MainActor in
                    guard showProgress, case .loadingModel = self.phase else { return }
                    self.phase = .loadingModel(progress: fraction, status: label)
                }
            }
            return true
        } catch {
            next.unload()
            if showProgress, !Task.isCancelled { phase = .failed(message: "Couldn't load \(name): \(error.localizedDescription)") }
            return false
        }
    }

    private func handleMemoryWarning() {
        lowMemory = true
        freeEngineIfIdle()
    }

    /// If nothing is running, free the model; it reloads on the next Speak.
    private func freeEngineIfIdle() {
        guard !isBusy, engineUses == 0, warmUpTask == nil else { return }
        engine?.unload()
        engine = nil
    }

    // MARK: - Leaving the app during a GPU reading

    private func enteredBackground() {
        inBackground = true
        guard !backgroundJob.hasGPU, let stopGPUPass else { return }
        passWasInterrupted = true
        stopGPUPass()
    }

    /// A GPU voice waits here while the app is in the background, unless the system granted it the GPU.
    private func waitForForeground() async {
        // Also while the app is on its way out (not active any more): GPU work begun then would still be running when iOS
        // puts the app away, and iOS closes an app for that.
        while inBackground || UIApplication.shared.applicationState != .active, !backgroundJob.hasGPU, !Task.isCancelled {
            // Kept from the text before this one. It would only stand still, and iOS would then stop the queue.
            if inBackground, backgroundJob.isWithoutGPU { backgroundJob.finish(success: true) }
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    /// One part of a reading. A GPU pass cut short because the app was left is made again on return.
    private func synthesizePart(_ text: String, engine: SpeechEngine, voice: String, speed: Float) async -> Result<[Float], Error> {
        while true {
            if engine.usesGPU { await waitForForeground() }
            if Task.isCancelled { return .failure(CancellationError()) }
            passWasInterrupted = false
            let finished = DispatchSemaphore(value: 0)
            let work = Task.detached(priority: .userInitiated) { () -> Result<[Float], Error> in
                defer { finished.signal() }
                do {
                    return .success(try await Self.synthesizeWithRetry(engine: engine, text: text, voice: voice, speed: speed))
                } catch {
                    return .failure(error)
                }
            }
            if engine.usesGPU {
                // The engine checks for a cancel at every step, so this takes a fraction of a second. Only VoxCPM2's first
                // step, which listens to the voice's recording, takes longer. iOS gives an app about five seconds here.
                stopGPUPass = {
                    work.cancel()
                    _ = finished.wait(timeout: .now() + 4.5)
                }
            }
            engineUses += 1
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            engineUses -= 1
            stopGPUPass = nil
            if lowMemory { freeEngineIfIdle() } // asked for while a stopped reading was finishing its pass
            if passWasInterrupted, !Task.isCancelled, case .failure = result { continue }
            return result
        }
    }

    // MARK: - Queue (Pro)

    /// Adds the text with the voice selected now. Returns false (and shows why) if it can't be queued.
    @discardableResult
    func enqueue(_ text: String) -> Bool {
        guard pro.ownsPro else { blocker = .queueNeedsPro; return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        // Already made: play it instead of making it again (the text stays in the box).
        if replay(trimmed) { return false }
        let item: ReadingQueue.Item
        if let imported = imports.item(id: settings.selectedImportID) {
            item = ReadingQueue.Item(text: trimmed, title: GenerationRecord.makeTitle(from: trimmed), model: .kokoro,
                                     voice: settings.importVoice(for: imported.id), importID: imported.id, voiceLabel: imported.name)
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
        if case .generating = phase { phase = .idle }
        if case .loadingModel = phase { phase = .idle }
        endBackgroundTask()
        // The cancelled job calls queuedJobEnded(), which starts the next one.
    }

    func resumeQueue() {
        guard pro.ownsPro else { blocker = .queueNeedsPro; return }
        queue.isPaused = false
        startNextQueuedIfIdle()
    }

    /// Starts the next queued text once nothing else is running (called when a reading or playback ends).
    func startNextQueuedIfIdle() {
        guard !queue.isPaused, !isBusy, !queue.waiting.isEmpty else { return }
        guard pro.ownsPro else { queue.isPaused = true; return } // Pro ended: Resume explains it
        guard let item = queue.startNext() else { return }
        runningQueueItem = item
        keepStoppedItem = false
        phase = .loadingModel(progress: 0, status: Self.gettingReady)
        let previous = job
        job = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            var ended = Ended.stopped
            if !Task.isCancelled {
                if let importID = item.importID {
                    if let imported = self.imports.item(id: importID) {
                        ended = await self.runImported(text: item.text, item: imported, voiceOverride: item.voice,
                                                       playWhenDone: false)
                    } else {
                        self.phase = .failed(message: "The voice for \u{201C}\(item.title)\u{201D} was deleted. Remove it from the queue, or add the voice again.")
                        ended = .notRun
                    }
                } else if let voice = item.voice, voice.hasPrefix(CustomVoice.idPrefix),
                          !CustomVoiceLibrary.load(from: AppPaths.customVoices).voices.contains(where: { $0.id == voice }) {
                    self.phase = .failed(message: "The voice for \u{201C}\(item.title)\u{201D} was deleted. Remove it from the queue, or add it again with another voice.")
                    ended = .notRun
                } else {
                    ended = await self.run(text: item.text, model: item.model,
                                           voiceOverride: item.voice.map { VoiceCatalog.current($0, for: item.model) }, playWhenDone: false)
                }
            }
            self.settle()
            self.queuedJobEnded(Task.isCancelled ? .stopped : ended)
        }
    }

    private func queuedJobEnded(_ ended: Ended) {
        runningQueueItem = nil
        if ended == .notRun || (ended == .stopped && keepStoppedItem) {
            // Its text isn't lost: it goes first when the queue is resumed.
            queue.putBack()
            queue.isPaused = true
        } else {
            queue.finishRunning()
        }
        startNextQueuedOrRest()
    }

    /// Another queued text is made after this one. Its turn may come in the background, where iOS doesn't let a new
    /// background job start, so the one that's running is kept for it.
    private var anotherFollows: Bool { !queue.isPaused && pro.ownsPro && !queue.waiting.isEmpty }

    /// The next queued text, or the end of the background job that was kept for it.
    private func startNextQueuedOrRest() {
        startNextQueuedIfIdle()
        if !isBusy { endBackgroundTask() }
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
    func blockerFor(text: String, model: ModelID, voice: String? = nil) -> Blocker? {
        guard EngineRegistry.isIncluded(model) else { return .notInThisBuild(model) }
        if let locked = ownVoiceBlocker(voice ?? settings.voice(for: model), model: model) { return locked }
        let fingerprint = settings.longTextPass == nil ? nil : Self.fingerprint(text)
        switch accessPolicy().decision(for: model, characterCount: text.count, fingerprint: fingerprint) {
        case .locked: return .needsPro(model)
        case .trialTextTooLong(let limit): return .trialTextTooLong(limit: limit)
        case .freeTextTooLong(let limit): return .freeTextTooLong(text: text, limit: limit)
        case .allowed, .trial: break
        }
        return models.variantToRun(model) == nil ? missingModelBlocker(model) : nil
    }

    private func missingModelBlocker(_ model: ModelID) -> Blocker {
        let anyRunnable = ModelCatalog.variants(for: model).contains { models.device.verdict(for: $0, alreadyInstalled: true).isOK }
        return anyRunnable ? .needsDownload(model) : .notSupportedOnDevice(model)
    }

    /// Your own voices are part of Pro: an ad try doesn't open them.
    private func ownVoiceBlocker(_ voice: String?, model: ModelID) -> Blocker? {
        guard let voice, voice.hasPrefix(CustomVoice.idPrefix), !pro.ownsPro else { return nil }
        return .importNeedsPro(Self.voiceName(voice, model: model))
    }

    func speak(_ text: String) {
        guard !isBusy else { return }
        if replay(text) { return }
        if let item = imports.item(id: settings.selectedImportID) {
            guard pro.ownsPro else { blocker = .importNeedsPro(item.name); return }
            guard EngineRegistry.canRunImports(of: item.kind) else { blocker = .importUnavailable(item.name); return }
            begin { await $0.runImported(text: text, item: item) }
            return
        }
        let model = settings.selectedModel
        if let reason = blockerFor(text: text, model: model) {
            blocker = reason
            return
        }
        begin { await $0.run(text: text, model: model) }
    }

    // MARK: - Same text again

    /// If this text was already read with the voice, quality and speed chosen now, plays that reading.
    private func replay(_ text: String) -> Bool {
        guard let recipe = currentRecipe(for: text), let record = library.finished(recipe: recipe) else { return false }
        if !isBusy { phase = .finished(record) } // the queue may be making another one
        clips.play(library.fileURL(for: record), title: record.title,
                   artist: VoiceCatalog.voices(for: record.model).first { $0.id == record.voice }?.name ?? record.voice)
        return true
    }

    /// The recipe a reading of this text would get now. Nil if the voice isn't on this device.
    private func currentRecipe(for text: String) -> String? {
        if let item = imports.item(id: settings.selectedImportID) {
            return recipe(text: text, source: Self.recipeSource(item), voice: settings.importVoice(for: item.id) ?? "",
                          precision: Self.variant(for: item).precision, hasSpeed: true)
        }
        let model = settings.selectedModel
        guard let variant = models.variantToRun(model) else { return nil }
        return recipe(text: text, source: model.rawValue, voice: usableVoice(settings.voice(for: model), model: model),
                      precision: variant.precision, hasSpeed: model.hasSpeedControl)
    }

    private static func recipeSource(_ item: ImportedModel) -> String { "import-\(item.id)" }

    /// Everything that changes how a reading sounds. The build number is part of it, so after an update that changes
    /// the voices the same text is made again instead of playing the old sound.
    private func recipe(text: String, source: String, voice: String, precision: Precision, hasSpeed: Bool) -> String {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        let speed = hasSpeed ? String(format: "%.2f", settings.speed) : ""
        let parts = [build, source, voice, precision.rawValue, speed, text.trimmingCharacters(in: .whitespacesAndNewlines)]
        return Self.sha256(parts.joined(separator: "\n"))
    }

    /// A saved voice that no longer exists (renamed preset, deleted custom voice) falls back to the default.
    private func usableVoice(_ voice: String?, model: ModelID) -> String {
        guard let voice, voice.hasPrefix(CustomVoice.idPrefix) || VoiceCatalog.voices(for: model).contains(where: { $0.id == voice })
        else { return VoiceCatalog.defaultVoice(for: model) }
        return voice
    }

    private static let gettingReady = "Getting ready…"
    private static let nothingToRead = "There's nothing in this text the voice can read. The voices read English."

    /// Starts a job. Busy from the tap on, so a second tap while a model is still loading can't start another one.
    private func begin(_ work: @escaping @MainActor (GenerationController) async -> Ended) {
        phase = .loadingModel(progress: 0, status: Self.gettingReady)
        // A stopped job may still be inside a blocking engine call; engines aren't thread-safe,
        // so the new job waits for the old one to return before touching the engine.
        let previous = job
        job = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            if !Task.isCancelled { _ = await work(self) }
            self.settle()
            self.startNextQueuedOrRest()
        }
    }

    /// A job that ended without a result (something blocked it) leaves the progress line behind: clear it.
    /// A stopped job doesn't touch it, because the line may already belong to the next one.
    private func settle() {
        if !Task.isCancelled, case .loadingModel = phase { phase = .idle }
    }

    private func runImported(text: String, item: ImportedModel, voiceOverride: String? = nil,
                             playWhenDone: Bool = true) async -> Ended {
        await pro.refreshEntitlement()
        guard pro.ownsPro else { blocker = .importNeedsPro(item.name); return .notRun }
        guard EngineRegistry.canRunImports(of: item.kind) else { blocker = .importUnavailable(item.name); return .notRun }
        _ = await warmUpTask?.value
        guard !Task.isCancelled else { return .stopped }
        guard await prepareImported(item), let engine = self.engine else { return .notRun }
        guard !Task.isCancelled else { return .stopped }
        // Piper voices borrow Kokoro's word guesser for words their word list lacks.
        WordGuesser.shared.setKokoroDirectory(KokoroEngine.wordGuesserDirectory(models: models))
        let voice = voiceOverride ?? settings.importVoice(for: item.id) ?? engine.defaultVoiceID
        let label = engine.voices.first { $0.id == voice }?.name ?? item.name
        let recipe = self.recipe(text: text, source: Self.recipeSource(item), voice: voiceOverride ?? settings.importVoice(for: item.id) ?? "",
                            precision: Self.variant(for: item).precision, hasSpeed: true)
        return await generate(text: text, engine: engine, voice: voice, voiceLabel: label,
                              variant: Self.variant(for: item), importedName: item.name, speedKey: nil, recipe: recipe,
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
            defer { self.settle() }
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

    /// The stop button. One ad is one reading: stopping one that already has audio uses up the ad it was made with, or
    /// the same text could be made again and again with other voices. iOS stopping it, a failure or the app closing doesn't.
    func stopByPerson() {
        if usesLongTextPass, case .generating(let done, _) = phase, done > 0 { settings.longTextPass = nil }
        stop(keepQueued: true) // a queued text isn't in the box any more, so it mustn't get lost
    }

    /// `keepQueued`: a queued text stays in the queue for later.
    func stop(keepQueued: Bool = false) {
        keepStoppedItem = keepQueued
        if !queue.waiting.isEmpty || runningQueueItem != nil { queue.isPaused = true }
        runningQueueItem = nil
        job?.cancel() // keep the handle: the next job waits for it to finish
        if case .generating = phase { phase = .idle }
        if case .loadingModel = phase { phase = .idle }
        endBackgroundTask()
    }

    private func run(text: String, model: ModelID, voiceOverride: String? = nil,
                     playWhenDone: Bool = true) async -> Ended {
        // Pro access is re-checked right before loading (spec §7: never trust a local flag alone).
        if model.tier == .pro {
            await pro.refreshEntitlement()
            if let locked = ownVoiceBlocker(voiceOverride ?? settings.voice(for: model), model: model) { blocker = locked; return .notRun }
            switch accessPolicy().decision(for: model, characterCount: text.count) {
            case .allowed, .trial: break
            case .locked: blocker = .needsPro(model); return .notRun
            case .trialTextTooLong(let limit): blocker = .trialTextTooLong(limit: limit); return .notRun
            case .freeTextTooLong(let limit): blocker = .freeTextTooLong(text: text, limit: limit); return .notRun
            }
        }

        _ = await warmUpTask?.value // never load the same model twice at once
        guard !Task.isCancelled else { return .stopped }
        guard let variant = models.variantToRun(model) else { blocker = missingModelBlocker(model); return .notRun }
        guard await prepare(variant), let engine = self.engine else { return .notRun }
        guard !Task.isCancelled else { return .stopped }

        // An ad try is used only once the model has actually loaded (a failed load doesn't waste it).
        let usesTry = model.tier == .pro && !pro.ownsPro
        if usesTry {
            var policy = accessPolicy()
            guard policy.consumeCredit(for: model) else { blocker = .needsPro(model); return .notRun }
            settings.trialCredits = policy.trialCredits
        }

        let voice = usableVoice(voiceOverride ?? settings.voice(for: model), model: model)
        settings.noteUsed(model, voice)
        let label = VoiceCatalog.voices(for: model).first { $0.id == voice }?.name
            ?? engine.voices.first { $0.id == voice }?.name ?? voice
        let recipe = self.recipe(text: text, source: model.rawValue, voice: voice, precision: variant.precision,
                            hasSpeed: model.hasSpeedControl)
        let ended = await generate(text: text, engine: engine, voice: voice, voiceLabel: label, variant: variant,
                                   importedName: nil, speedKey: model, recipe: recipe, playWhenDone: playWhenDone)
        // It went wrong, and an ad was watched for it: the try comes back.
        if usesTry, ended == .notRun { settings.addTry(for: model) }
        return ended
    }

    /// Splits the text, generates chunk by chunk, saves, then plays. Shared by built-in and imported models.
    /// `voiceLabel` is what the Library shows for the voice. `speedKey`: where to record the measured speed.
    private func generate(text: String, engine: SpeechEngine, voice: String, voiceLabel: String,
                          variant: ModelVariant, importedName: String?, speedKey: ModelID?, recipe: String,
                          playWhenDone: Bool = true) async -> Ended {
        let model = variant.model
        let maxChars = lowMemory ? max(60, engine.maxChunkCharacters / 2) : engine.maxChunkCharacters
        lowMemory = false // only this reading; another warning sets it again
        // Numbers, money, times and short forms become words first ("$5" → "five dollars"); the Library keeps the original.
        // Busy from here on, so a second tap can't start another job while the text is prepared
        // (Piper voices may learn new words first, which takes a moment).
        phase = .loadingModel(progress: 1, status: Self.gettingReady)
        // Off the main thread: a whole book takes seconds, and the screen would freeze meanwhile.
        // Stop ends it between two blocks of text.
        let normalizing = Task.detached(priority: .userInitiated) { TextNormalizer.normalize(text) }
        let normalized = await withTaskCancellationHandler { await normalizing.value } onCancel: { normalizing.cancel() }
        guard !Task.isCancelled else { return .stopped }
        engineUses += 1
        let prepared = await engine.prepareText(normalized)
        engineUses -= 1
        let chunks = await Task.detached(priority: .userInitiated) { TextChunker(maxCharacters: maxChars).chunks(for: prepared) }.value
        guard !Task.isCancelled else { return .stopped }
        guard !chunks.isEmpty else { phase = .failed(message: Self.nothingToRead); return .notRun }

        let sampleRate = engine.sampleRate
        let speed = Float(settings.speed)
        let fileName = "\(UUID().uuidString).caf"
        let fileURL = AppPaths.generations.appendingPathComponent(fileName)
        // Built-in voices are stored by ID (the Library looks up their names); others by name.
        let storedVoice = VoiceCatalog.voices(for: model).contains { $0.id == voice } && importedName == nil ? voice : voiceLabel
        var record = GenerationRecord(model: model, voice: storedVoice, precision: variant.precision, fileName: fileName,
                                      characterCount: text.count, durationSeconds: 0,
                                      title: GenerationRecord.makeTitle(from: text), isComplete: false,
                                      importedName: importedName, recipe: recipe)

        let writer: CAFWriter
        library.begin(record)
        do {
            writer = try CAFWriter(url: fileURL, sampleRate: sampleRate)
        } catch {
            library.discard(fileName)
            phase = .failed(message: "Couldn't save audio: \(error.localizedDescription)")
            return .notRun
        }
        if backgroundJob.start(title: record.title, totalParts: chunks.count, needsGPU: engine.usesGPU,
                                         onExpire: { [weak self] in self?.stop(keepQueued: true) }) {
            needsAppOpen = false
        } else {
            needsAppOpen = true
            beginBackgroundTask()
        }
        usesLongTextPass = !pro.ownsPro && hasLongTextPass(for: text)
        phase = .generating(done: 0, total: chunks.count)

        var generatedCharacters = 0
        var generationSeconds = 0.0

        func saveRecord(complete: Bool) {
            record.durationSeconds = AudioMath.durationSeconds(sampleCount: writer.framesWritten, sampleRate: sampleRate)
            record.isComplete = complete
            try? writer.close()
            if writer.framesWritten > 0 { library.save(record) } else { library.discard(fileName) }
        }

        for chunk in chunks {
            if Task.isCancelled { saveRecord(complete: false); return .stopped }

            if DeviceInfo.isOverheating { try? await Task.sleep(for: .milliseconds(300)) }

            let started = Date()
            let result = await synthesizePart(chunk.text, engine: engine, voice: voice, speed: speed)
            if Task.isCancelled { saveRecord(complete: false); return .stopped } // Stop tapped mid-chunk
            generationSeconds += Date().timeIntervalSince(started)
            generatedCharacters += chunk.text.count

            switch result {
            case .success(let raw):
                var samples = AudioMath.peakNormalized(raw)
                samples = AudioMath.withEdgeFades(samples, sampleRate: sampleRate)
                samples += AudioMath.pause(sampleRate: sampleRate, endsParagraph: chunk.endsParagraph)
                do { try writer.append(samples) } catch {
                    phase = .failed(message: "Couldn't save audio: \(error.localizedDescription)")
                    endBackgroundTask()
                    saveRecord(complete: false)
                    return .notRun
                }
            case .failure where !TextChunker.hasLatinLetters(chunk.text):
                break // a line in another script the voice can't say: the rest is still read
            case .failure(let error):
                phase = .failed(message: "Generation failed: \(error.localizedDescription)")
                endBackgroundTask()
                saveRecord(complete: false)
                return .notRun
            }
            phase = .generating(done: chunk.index + 1, total: chunks.count)
            backgroundJob.update(done: chunk.index + 1, total: chunks.count)
        }

        if generationSeconds > 0.5, let speedKey {
            settings.recordSpeed(Double(generatedCharacters) / generationSeconds, for: speedKey)
        }
        saveRecord(complete: true) // keeps nothing if nothing could be read
        guard writer.framesWritten > 0 else {
            phase = .failed(message: Self.nothingToRead)
            endBackgroundTask()
            return .notRun
        }
        // One ad, one reading (see also stopByPerson).
        if usesLongTextPass { settings.longTextPass = nil }
        phase = .finished(record)
        // Not over a voice recording being made: the microphone would pick it up.
        if playWhenDone, !Task.isCancelled, !VoiceRecorder.isActive {
            clips.toggle(library.fileURL(for: record), title: record.title, artist: voiceLabel)
        }
        settings.completedReadings += 1
        if settings.completedReadings == 3 { wantsReview = true }
        if !anotherFollows {
            backgroundJob.finish(success: true)
            endBackgroundTask()
        }
        return .done
    }

    /// If a chunk fails (e.g. memory pressure), retry it once in smaller pieces before giving up.
    nonisolated private static func synthesizeWithRetry(
        engine: SpeechEngine, text: String, voice: String, speed: Float
    ) async throws -> [Float] {
        do {
            return try await engine.synthesize(text, voice: voice, speed: speed)
        } catch {
            if error is CancellationError || Task.isCancelled { throw error }
            let smaller = TextChunker(maxCharacters: max(40, text.count / 2)).chunks(for: text)
            guard smaller.count > 1 else { throw error }
            var all: [Float] = []
            for piece in smaller {
                all += try await engine.synthesize(piece.text, voice: voice, speed: speed)
            }
            return all
        }
    }

    // MARK: - Background time

    private func beginBackgroundTask() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "speech-generation") { [weak self] in
            Task { @MainActor in self?.endBackgroundTask() }
        }
    }

    private func endBackgroundTask() {
        needsAppOpen = false
        backgroundJob.finish(success: false) // no-op if the job already finished successfully
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}
