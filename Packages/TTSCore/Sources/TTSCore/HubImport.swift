import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A Hugging Face link's files, looked up once (names, sizes, hashes; nothing downloaded yet).
public struct HubListing: Sendable {
    public var location: HFLocation
    /// Path relative to the linked folder → file.
    public var files: [String: RemoteFile]
    /// The repo asks people to accept terms first, so downloads would fail.
    public var gated: Bool

    public init(location: HFLocation, files: [String: RemoteFile], gated: Bool) {
        self.location = location
        self.files = files
        self.gated = gated
    }

    public var sizes: [String: Int64] { files.mapValues(\.size) }
}

/// A plan ready to download, with the settings files already read.
public struct HubPlan: Sendable {
    public var plan: ImportPlan
    /// Settings files already fetched (path → contents); written to disk instead of downloaded again.
    public var texts: [String: String]
    /// Same files as `plan.files`, with where to get them.
    public var downloads: [RemoteFile]
    /// "owner/repo@path/to/model", to spot the same voice added twice.
    public var origin: String
}

/// The Hugging Face side of importing, shared by the app and the test tool (tools/importlab) so both run the
/// same steps: list the link's files → `ImportInspector.firstStep` (maybe ask which voice) → `plan`.
public enum HubImporter {
    /// GET a URL: body and HTTP status. The app passes URLSession; tests pass canned data.
    public typealias Fetch = @Sendable (URL) async throws -> (Data, Int)

    /// GET part of a file (a Range request): body and HTTP status.
    public typealias FetchPart = @Sendable (URL, Range<Int64>) async throws -> (Data, Int)

    /// Look up the files at a link. Throws `ImportProblem`.
    public static func listing(for location: HFLocation, fetch: Fetch) async throws -> HubListing {
        let source = location.source
        let data = try await get(source.listingURL, fetch: fetch)
        guard let remote = try? source.files(fromListing: data) else { throw ImportProblem.busy }
        let prefix = location.folder.isEmpty ? "" : location.folder + "/"
        var files: [String: RemoteFile] = [:]
        for file in remote where file.path.hasPrefix(prefix) {
            let relative = String(file.path.dropFirst(prefix.count))
            guard ImportPaths.isSafeRelative(relative) else { continue } // never write outside the import folder
            files[relative] = file
        }
        // A folder that isn't in the repo (typo, or a renamed folder) lists nothing.
        if files.isEmpty { throw ImportProblem.notFound }
        return HubListing(location: location, files: files, gated: RemoteSource.isGated(listing: data))
    }

    /// What to do with a link: `ImportInspector.firstStep`, but voices that wouldn't work are left out of the list.
    /// Names like "en_US-amy" are trusted here (`plan` checks the picked one); the others are checked first.
    public static func firstStep(_ listing: HubListing, kinds: Set<ImportKind> = Set(ImportKind.allCases),
                                 part: @escaping FetchPart, fetch: @escaping Fetch) async throws -> ImportStep {
        let step = ImportInspector.firstStep(files: listing.sizes, repo: listing.location.repo)
        guard case .choose(let choices) = step else { return step }
        if listing.gated { return .problem(.gated) }
        let unsure = choices.indices.filter { !choices[$0].isNamedEnglish }
        var problems: [Int: ImportProblem] = [:]
        try await withThrowingTaskGroup(of: (Int, ImportProblem?).self) { group in
            var waiting = unsure[...]
            func startNext() {
                guard let i = waiting.popFirst() else { return }
                group.addTask {
                    do {
                        _ = try await plan(listing, paths: choices[i].files, kinds: kinds, part: part, fetch: fetch)
                        return (i, nil)
                    } catch let problem as ImportProblem where problem != .offline {
                        // Hugging Face being busy says nothing about the voice: it's checked again when picked.
                        return (i, problem == .busy ? nil : problem)
                    }
                }
            }
            for _ in 0..<6 { startNext() }
            while let (i, problem) = try await group.next() {
                problems[i] = problem
                startNext()
            }
        }
        return ImportInspector.narrowed(choices.enumerated().map { ($1, problems[$0]) })
    }

    /// Read the settings files for `paths` (from `firstStep`), check that the app can run the model, and decide what to
    /// download. The model file itself is checked by its two ends, so a wrong one is refused before the download.
    /// `kinds`: what this build of the app has engines for. Throws `ImportProblem`.
    public static func plan(_ listing: HubListing, paths: [String], kinds: Set<ImportKind> = Set(ImportKind.allCases),
                            part: FetchPart, fetch: Fetch) async throws -> HubPlan {
        var files: [String: RemoteFile] = [:]
        for path in paths { files[path] = listing.files[path] }
        let sizes = files.mapValues(\.size)

        if listing.gated {
            // A model that can't run anyway gets that reason; one that could run is blocked by its terms.
            if case .failure(let problem) = ImportInspector.inspect(files: sizes, read: { _ in nil }),
               [.pytorch, .gguf, .coreML, .bareSafetensors, .notPiperONNX, .unrecognized].contains(problem) {
                throw problem
            }
            throw ImportProblem.gated
        }

        var texts: [String: String] = [:]
        for path in ImportInspector.needsTexts(paths) ? ImportInspector.textsToRead(files: sizes) : [] {
            guard let file = files[path] else { continue }
            try Task.checkCancellation()
            texts[path] = String(data: try await get(file.url, fetch: fetch), encoding: .utf8)
        }
        let plan: ImportPlan
        switch ImportInspector.inspect(files: sizes, read: { texts[$0] }) {
        case .failure(let problem):
            if let family = builtInFamilyIfRefused(problem, repo: listing.location.repo) { throw ImportProblem.alreadyInApp(family) }
            throw problem
        case .success(var p):
            guard kinds.contains(p.kind) else { throw ImportProblem.engineMissing(p.kind) }
            if p.kind == .zonos3 {
                // The exact ZONOS3-Mini the app downloads itself: no point storing it twice.
                let builtIn = ModelCatalog.variants(for: .zonos3Mini).compactMap { RemoteSource.forVariant($0)?.repo }
                if builtIn.contains(listing.location.repo) {
                    throw ImportProblem.alreadyInApp("ZONOS3-Mini")
                }
                if listing.location.folder.isEmpty, p.name == ImportInspector.defaultZonosName {
                    p.name = String(listing.location.repo.split(separator: "/").last ?? "")
                }
            }
            plan = p
        }
        if plan.kind == .piper { try await checkPiper(plan, listing: listing, texts: texts, part: part, fetch: fetch) }
        let folder = listing.location.folder
        let modelPath = folder.isEmpty ? plan.modelFile : folder + "/" + plan.modelFile
        return HubPlan(plan: plan, texts: texts.filter { plan.files.contains($0.key) },
                       downloads: plan.files.compactMap { files[$0] },
                       origin: listing.location.repo + "@" + modelPath)
    }

    /// How much of the end of a model file is read: its inputs and metadata take a few KB.
    static let tailBytes: Int64 = 65_536

    /// Everything about a Piper voice that can be known without downloading it: the same checks as `PiperFileCheck`
    /// makes afterwards, on the file's first and last bytes. Speech recognition models, for one, also come as an .onnx
    /// file with a tokens.txt, and voices in other languages don't always say so in their names.
    static func checkPiper(_ plan: ImportPlan, listing: HubListing, texts: [String: String], part: FetchPart,
                           fetch: Fetch) async throws {
        guard let file = listing.files[plan.modelFile], file.size > 0 else { throw ImportProblem.notPiperONNX }
        // Weights kept in a second file, which the voice engine can't open.
        if [".data", "_data"].contains(where: { listing.files[plan.modelFile + $0] != nil }) { throw ImportProblem.notPiperONNX }

        let head = try await get(file.url, 0..<min(4_096, file.size), part: part)
        guard let graph = ONNXSummary.graphRange(head: head), graph.upperBound <= file.size else { throw ImportProblem.notPiperONNX }
        let start = max(0, graph.upperBound - tailBytes)
        // Only small things follow the graph; anything else isn't a model the app knows.
        guard file.size - graph.upperBound < 1_000_000 else { throw ImportProblem.notPiperONNX }
        let tail = try await get(file.url, start..<file.size, part: part)
        guard var summary = ONNXSummary.parse(tail: tail, graphEnd: Int(graph.upperBound - start)) else {
            throw ImportProblem.notPiperONNX
        }

        let tokens: String
        if let config = plan.piperConfigFile, let text = texts[config] {
            let info = try PiperConfig(json: Data(text.utf8))
            tokens = PiperConversion.tokens(info)
            for (key, value) in PiperConversion.metadata(info) { summary.metadata[key, default: []].append(value) }
        } else if let list = plan.tokensFile.flatMap({ listing.files[$0] }), list.size <= 3_000_000 {
            tokens = String(decoding: try await get(list.url, fetch: fetch), as: UTF8.self)
        } else {
            throw ImportProblem.notPiperONNX
        }
        guard let sounds = SoundList(tokens), PiperFileCheck.runs(summary, sounds: sounds) else { throw ImportProblem.notPiperONNX }
        if let problem = PiperFileCheck.englishProblem(summary, sounds: sounds) { throw problem }
    }

    /// Part of a file. A server that ignores the range and sends everything is fine too.
    private static func get(_ url: URL, _ range: Range<Int64>, part: FetchPart) async throws -> Data {
        let data = try await retrying { try await part(url, range) }
        let wanted = Int(range.count)
        if data.count == wanted { return data }
        guard Int64(data.count) >= range.upperBound else { throw ImportProblem.busy }
        return Data(data.dropFirst(Int(range.lowerBound)).prefix(wanted))
    }

    /// Kokoro/VoxCPM2/Caramel repos whose files can't be imported: say the model is already in the app.
    static func builtInFamilyIfRefused(_ problem: ImportProblem, repo: String) -> String? {
        switch problem {
        case .pytorch, .gguf, .coreML, .bareSafetensors, .unrecognized, .notPiperONNX, .zonosFormat:
            return ImportInspector.builtInFamily(repo)
        default:
            return nil
        }
    }

    /// GET with the status checked.
    static func get(_ url: URL, fetch: Fetch) async throws -> Data { try await retrying { try await fetch(url) } }

    /// Hugging Face sometimes answers 429 or 5xx for a moment: one retry.
    private static func retrying(_ request: () async throws -> (Data, Int)) async throws -> Data {
        for attempt in 0..<2 {
            let (data, status) = try await guarded(request)
            guard let problem = ImportProblem.forHTTPStatus(status) else { return data }
            if problem == .busy, attempt == 0 {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                continue
            }
            throw problem
        }
        throw ImportProblem.busy
    }

    /// Network failures in plain words.
    static func guarded<T>(_ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let error as URLError {
            switch error.code {
            case .notConnectedToInternet, .dataNotAllowed, .networkConnectionLost, .internationalRoamingOff:
                throw ImportProblem.offline
            case .cancelled:
                throw CancellationError()
            default:
                throw ImportProblem.busy
            }
        }
    }
}
