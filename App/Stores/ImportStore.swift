import Foundation
import Observation
import TTSCore

/// Models the user imported (Pro): from Files, or from a Hugging Face link. See docs/IMPORTING.md.
/// Each lives in Application Support/Imported/<id>/ with a manifest.json written last, so a half-finished
/// import is never listed.
@MainActor
@Observable
final class ImportStore {
    enum Phase: Equatable {
        case idle
        case working(status: String, progress: Double?)
        /// The link or folder holds several voices: the user picks one (`choose`).
        case choosing([ImportChoice])
        case failed(String)
        case finished(ImportedModel)
    }

    private(set) var items: [ImportedModel] = []
    private(set) var phase: Phase = .idle
    private var job: Task<Void, Never>?
    /// Goes up with every import and every Cancel, so late progress from a cancelled import can't show up again.
    private var run = 0
    /// What to carry on with once a voice is picked.
    private var resume: CarryOn?
    typealias CarryOn = @MainActor ([String]) async -> Void
    private let settings: AppSettings

    /// Text files read while deciding what an import is (config.json, .onnx.json, tokens.txt).
    nonisolated private static let maxTextBytes: Int64 = 3_000_000

    nonisolated private static func text(at file: (URL, Int64)?) -> String? {
        guard let (url, size) = file, size <= maxTextBytes else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    init(settings: AppSettings) {
        self.settings = settings
        reload()
    }

    var isWorking: Bool { if case .working = phase { return true } else { return false } }

    func item(id: String?) -> ImportedModel? { id.flatMap { id in items.first { $0.id == id } } }

    func directory(for item: ImportedModel) -> URL { AppPaths.imports.appendingPathComponent(item.id, isDirectory: true) }

    func reload() {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: AppPaths.imports, includingPropertiesForKeys: nil)) ?? []
        var found: [ImportedModel] = []
        for folder in folders {
            let manifest = folder.appendingPathComponent("manifest.json")
            if let data = try? Data(contentsOf: manifest), let item = try? JSONDecoder().decode(ImportedModel.self, from: data) {
                found.append(item)
            } else if folder.lastPathComponent.hasSuffix(".partial"), !isWorking {
                try? fm.removeItem(at: folder) // an import that was interrupted (not one running now)
            }
        }
        items = found.sorted { $0.addedAt > $1.addedAt }
        if let id = settings.selectedImportID, !items.contains(where: { $0.id == id }) { settings.selectedImportID = nil }
    }

    func delete(_ item: ImportedModel) {
        try? FileManager.default.removeItem(at: directory(for: item))
        if settings.selectedImportID == item.id { settings.selectedImportID = nil }
        settings.setImportVoice(nil, for: item.id)
        reload()
    }

    func rename(_ item: ImportedModel, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = item
        updated.name = String(trimmed.prefix(60))
        try? writeManifest(updated, in: directory(for: item))
        reload()
    }

    func cancel() {
        run += 1
        job?.cancel()
        job = nil
        resume = nil
        phase = .idle
    }

    func clearResult() { if !isWorking { phase = .idle; resume = nil } }

    /// The voice picked from `.choosing`.
    func choose(_ choice: ImportChoice) {
        guard case .choosing = phase, let resume else { return }
        self.resume = nil
        run += 1
        phase = .working(status: "Checking the voice…", progress: nil) // a second tap does nothing
        job = Task { await resume(choice.files) }
    }

    /// Every step of an import reports through here: a cancelled one says nothing more (a late "Working…" would lock
    /// the screen for good).
    private func show(_ new: Phase) {
        if !Task.isCancelled { phase = new }
    }

    /// Shows a choice list or carries on, after the first look at the file names.
    private func handle(_ step: ImportStep, then carryOn: @escaping CarryOn) async {
        guard !Task.isCancelled else { return }
        switch step {
        case .problem(let problem): show(.failed(problem.message))
        case .use(let paths): await carryOn(paths)
        case .choose(let choices):
            resume = carryOn
            show(.choosing(choices))
        }
    }

    // MARK: - From Files

    /// `urls`: files and/or one folder picked in the Files app.
    func importLocal(_ urls: [URL]) {
        guard !isWorking else { return }
        run += 1
        job = Task { await runLocal(urls) }
    }

    private func runLocal(_ urls: [URL]) async {
        show(.working(status: "Reading files…", progress: nil))
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }

        // Relative path → (source file, size)
        var files: [String: (URL, Int64)] = [:]
        let fm = FileManager.default
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let base = url.lastPathComponent
                let walker = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
                while let file = walker?.nextObject() as? URL {
                    let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    guard values?.isRegularFile == true else { continue }
                    let rel = base + "/" + file.path.dropFirst(url.path.count + 1)
                    files[rel] = (file, Int64(values?.fileSize ?? 0))
                }
            } else {
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                files[url.lastPathComponent] = (url, Int64(size))
            }
        }

        let all = files
        let step = ImportInspector.firstStep(files: files.mapValues(\.1)) { Self.text(at: all[$0]) }
        await handle(step) { [weak self] paths in
            await self?.copyLocal(paths, from: all, scoped: urls)
        }
    }

    private func copyLocal(_ paths: [String], from all: [String: (URL, Int64)], scoped urls: [URL]) async {
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        var files: [String: (URL, Int64)] = [:]
        for path in paths { files[path] = all[path] }
        let plan: ImportPlan
        switch ImportInspector.inspect(files: files.mapValues(\.1), read: { Self.text(at: files[$0]) }) {
        case .failure(let problem): show(.failed(problem.message)); return
        case .success(let p): plan = p
        }
        if let message = refusal(for: plan) { show(.failed(message)); return }

        let id = UUID().uuidString
        let staging = AppPaths.imports.appendingPathComponent(id + ".partial", isDirectory: true)
        let picked = files
        do {
            show(.working(status: "Copying \(SizeFormatter.string(fromBytes: plan.bytes))…", progress: nil))
            let copy = Task.detached(priority: .userInitiated) { () throws -> Bool in
                for path in plan.files {
                    if Task.isCancelled { return false }
                    guard let (source, _) = picked[path] else { continue }
                    let relative = ImportStore.stripRoot(path, plan: plan)
                    guard ImportPaths.isSafeRelative(relative) else { continue } // stays inside the import folder
                    // Links could point anywhere; only real files are copied.
                    if (try? source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true { continue }
                    let target = staging.appendingPathComponent(relative)
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: source, to: target)
                }
                return true
            }
            let copied = try await withTaskCancellationHandler { try await copy.value } onCancel: { copy.cancel() }
            guard copied, !Task.isCancelled else { try? fm.removeItem(at: staging); return }
            try await finish(plan: plan, id: id, staging: staging, source: "Files")
        } catch {
            try? fm.removeItem(at: staging)
            fail(error)
        }
    }

    // MARK: - From Hugging Face

    func importFromHuggingFace(_ link: String) {
        guard !isWorking else { return }
        guard let location = HFLocation.parse(link) else { show(.failed(HFLocation.problem(with: link).message)); return }
        run += 1
        show(.working(status: "Looking up \(location.repo)…", progress: nil))
        job = Task { await runHub(location) }
    }

    private func runHub(_ location: HFLocation) async {
        show(.working(status: "Looking up \(location.repo)…", progress: nil))
        do {
            let listing = try await HubImporter.listing(for: location, fetch: Self.fetch)
            show(.working(status: "Checking the voice…", progress: nil))
            let step = try await HubImporter.firstStep(listing, kinds: EngineRegistry.importKinds, part: Self.fetchPart, fetch: Self.fetch)
            await handle(step) { [weak self] paths in
                await self?.downloadHub(listing, paths: paths)
            }
        } catch {
            fail(error)
        }
    }

    private func downloadHub(_ listing: HubListing, paths: [String]) async {
        let fm = FileManager.default
        var staging: URL?
        do {
            show(.working(status: "Checking the voice…", progress: nil))
            let hub = try await HubImporter.plan(listing, paths: paths, kinds: EngineRegistry.importKinds,
                                                 part: Self.fetchPart, fetch: Self.fetch)
            let plan = hub.plan
            if let existing = items.first(where: { $0.origin == hub.origin }) {
                throw ImportProblem.alreadyImported(existing.name)
            }
            if let message = refusal(for: plan) { show(.failed(message)); return }

            let id = UUID().uuidString
            let folder = AppPaths.imports.appendingPathComponent(id + ".partial", isDirectory: true)
            staging = folder
            let prefix = listing.location.folder.isEmpty ? "" : listing.location.folder + "/"
            var done: Int64 = 0
            for file in hub.downloads {
                try Task.checkCancellation()
                let path = String(file.path.dropFirst(prefix.count))
                let relative = Self.stripRoot(path, plan: plan)
                guard ImportPaths.isSafeRelative(relative) else { throw ImportProblem.unrecognized }
                let target = folder.appendingPathComponent(relative)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if let text = hub.texts[path] {
                    try text.write(to: target, atomically: true, encoding: .utf8)
                } else {
                    let before = done, current = run
                    try await download(file, to: target) { fraction in
                        guard current == self.run else { return }
                        let bytes = before + Int64(Double(file.size) * fraction)
                        self.phase = .working(status: "Downloading \(SizeFormatter.string(fromBytes: bytes)) of \(SizeFormatter.string(fromBytes: plan.bytes))",
                                              progress: plan.bytes > 0 ? Double(bytes) / Double(plan.bytes) : nil)
                    }
                }
                done += file.size
            }
            try await finish(plan: plan, id: id, staging: folder,
                             source: "huggingface.co/\(listing.location.repo)", origin: hub.origin)
        } catch {
            if let staging { try? fm.removeItem(at: staging) }
            fail(error)
        }
    }

    /// Plain words for whatever went wrong (nothing for a cancel).
    private func fail(_ error: Error) {
        if Task.isCancelled || error is CancellationError { return }
        if let problem = error as? ImportProblem {
            show(.failed(problem.message))
        } else if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled: return
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                show(.failed(settings.wifiOnlyDownloads && NetworkWatch.shared.onMobileData
                    ? "This needs Wi-Fi. To use mobile data, turn off Download on Wi-Fi only in Settings, then try again."
                    : ImportProblem.offline.message))
            default:
                show(.failed(ImportProblem.busy.message))
            }
        } else {
            show(.failed("Couldn't import: \(error.localizedDescription)"))
        }
    }

    nonisolated private static let fetch: HubImporter.Fetch = { url in
        let (data, response) = try await URLSession.shared.data(from: url)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// The first or last bytes of a model, to check it before downloading it. Never cached: the cache could answer one
    /// range with another.
    nonisolated private static let fetchPart: HubImporter.FetchPart = { url, range in
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// One file, with progress. Follows the Wi-Fi-only setting.
    private func download(_ file: RemoteFile, to target: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        let watcher = ProgressWatcher(progress)
        defer { watcher.stop() }
        let (temp, response) = try await URLSession.shared.download(for: request(file.url), delegate: watcher)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if let problem = ImportProblem.forHTTPStatus(status) {
            try? FileManager.default.removeItem(at: temp)
            throw problem
        }
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: temp, to: target)
        if let expected = file.sha256?.lowercased() {
            let actual = try await Task.detached(priority: .utility) { try DownloadManager.sha256(of: target) }.value
            if actual != expected { throw ImportProblem.damagedDownload }
        }
    }

    // MARK: - Finishing

    private func finish(plan: ImportPlan, id: String, staging: URL, source: String, origin: String? = nil) async throws {
        let fm = FileManager.default
        let model = Self.stripRoot(plan.modelFile, plan: plan)
        var tokens = plan.tokensFile.map { Self.stripRoot($0, plan: plan) }
        var lexicon: String?

        if plan.kind == .piper {
            show(.working(status: "Setting up the voice…", progress: nil))
            // Every Piper voice reads with it, also one that needs no converting.
            try await ensureLexicon()
            try Task.checkCancellation()
        }
        if plan.kind == .piper, let config = plan.piperConfigFile {
            let configURL = staging.appendingPathComponent(Self.stripRoot(config, plan: plan))
            let modelURL = staging.appendingPathComponent(model)
            let result = try await Task.detached(priority: .userInitiated) {
                try PiperConversion.convert(model: modelURL, config: configURL, sharedLexicon: AppPaths.sharedLexicon)
            }.value
            tokens = String(result.tokens.path.dropFirst(staging.path.count + 1))
            lexicon = result.lexicon.map { String($0.path.dropFirst(staging.path.count + 1)) }
        }

        if plan.kind == .piper, let tokens {
            // Files the voice engine can't use would close the app: refuse them here, with a message.
            let modelURL = staging.appendingPathComponent(model), tokensURL = staging.appendingPathComponent(tokens)
            try await Task.detached(priority: .userInitiated) {
                try PiperFileCheck.prepare(model: modelURL, tokens: tokensURL)
                try PiperFileCheck.requireEnglish(model: modelURL, tokens: tokensURL)
            }.value
        }
        try Task.checkCancellation() // Cancel was tapped while it was being set up

        let item = ImportedModel(id: id, name: plan.name, kind: plan.kind, sampleRate: plan.sampleRate,
                                 speakers: plan.speakers, bytes: plan.bytes, source: source,
                                 modelFile: model, tokensFile: tokens, lexiconFile: lexicon, origin: origin)
        let final = AppPaths.imports.appendingPathComponent(id, isDirectory: true)
        // The manifest goes in before the folder gets its name, so there's never a voice folder the app can't list.
        try writeManifest(item, in: staging)
        if item.kind == .piper {
            show(.working(status: "Testing the voice…", progress: nil))
            try await Self.tryOut(item, in: staging)
            try Task.checkCancellation()
        }
        try fm.moveItem(at: staging, to: final)
        reload()
        // They added it to use it: make it the voice now (choosing a voice in the voice menu switches back).
        settings.selectedImportID = item.id
        show(.finished(item))
    }

    /// Reads one sentence with a new voice, unheard. Some voices have all the right files and still only make noise
    /// (their training or export went wrong), and nothing in the files shows it.
    private static func tryOut(_ item: ImportedModel, in folder: URL) async throws {
        let variant = GenerationController.variant(for: item)
        guard let engine = EngineRegistry.makeEngine(for: item.kind) else { throw ImportProblem.engineMissing(item.kind) }
        // Next to a big model there may be no room for a second one: the voice is then added without the test.
        let free = DeviceInfo.current().availableMemoryBytes
        guard free <= 0 || free >= variant.ramBytes * 2 else { return }
        let works = try await Task.detached(priority: .userInitiated) { () throws -> Bool in
            defer { engine.unload() }
            do {
                try await engine.load(variant, from: folder) { _, _ in }
                let samples = try await engine.synthesize(VoiceTrial.sentence, voice: engine.defaultVoiceID, speed: 1)
                return VoiceTrial.soundsLikeSpeech(samples, sampleRate: engine.sampleRate)
            } catch is EngineError { return false }
        }.value
        if !works { throw ImportProblem.onlyNoise }
    }

    /// The shared English word list, downloaded once. Checked, so a cut-off file or an error page is never used.
    func ensureLexicon() async throws {
        let list = AppPaths.sharedLexicon
        if FileManager.default.fileExists(atPath: list.path) {
            if await Task.detached(priority: .userInitiated, operation: { PiperLexicon.isUsable(list) }).value { return }
        }
        if isWorking { show(.working(status: "Downloading the English word list (6 MB)…", progress: nil)) }
        let (temp, response) = try await URLSession.shared.download(for: request(AppConfig.piperLexiconURL))
        defer { try? FileManager.default.removeItem(at: temp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        guard await Task.detached(priority: .userInitiated, operation: { PiperLexicon.isUsable(temp) }).value else {
            throw ImportProblem.damagedDownload
        }
        try? FileManager.default.removeItem(at: list)
        try FileManager.default.moveItem(at: temp, to: list)
    }

    /// Follows the Wi-Fi-only setting.
    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.allowsExpensiveNetworkAccess = !settings.wifiOnlyDownloads
        request.allowsConstrainedNetworkAccess = !settings.wifiOnlyDownloads
        return request
    }

    private func writeManifest(_ item: ImportedModel, in folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(item).write(to: folder.appendingPathComponent("manifest.json"), options: .atomic)
    }

    /// Why this device or build can't take the import, or nil.
    private func refusal(for plan: ImportPlan) -> String? {
        if !EngineRegistry.canRunImports(of: plan.kind) {
            return ImportProblem.engineMissing(plan.kind).message
        }
        // The model has to fit in memory with room to spare.
        let memory = Int64(ProcessInfo.processInfo.physicalMemory)
        if plan.bytes * 2 > memory {
            return "This model is \(SizeFormatter.string(fromBytes: plan.bytes)), too big for this device's memory."
        }
        let free = (try? AppPaths.imports.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage) ?? Int64.max
        if plan.bytes + 200_000_000 > free {
            return "Not enough free storage. This needs \(SizeFormatter.string(fromBytes: plan.bytes))."
        }
        return nil
    }

    /// Imported files are stored without the picked folder's own name ("amy/medium/x.onnx" → "x.onnx"),
    /// keeping any subfolders below the model's root (ZONOS: lm/, codec/...).
    nonisolated static func stripRoot(_ path: String, plan: ImportPlan) -> String {
        let root: String
        switch plan.kind {
        case .piper: root = (plan.modelFile as NSString).deletingLastPathComponent
        case .zonos3: root = ((plan.modelFile as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        }
        guard !root.isEmpty, path.hasPrefix(root + "/") else { return path }
        return String(path.dropFirst(root.count + 1))
    }
}

/// Reports a download's progress from its task (URLSession's async download has no progress callback).
private final class ProgressWatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @MainActor (Double) -> Void
    private var observation: NSKeyValueObservation?

    init(_ report: @escaping @MainActor (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted, options: [.new]) { [report] progress, _ in
            let fraction = progress.fractionCompleted
            Task { @MainActor in report(fraction) }
        }
    }

    func stop() { observation?.invalidate() }
}
