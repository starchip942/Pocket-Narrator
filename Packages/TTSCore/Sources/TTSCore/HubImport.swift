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

    /// Read the settings files for `paths` (from `firstStep`) and decide what to download. Throws `ImportProblem`.
    public static func plan(_ listing: HubListing, paths: [String], fetch: Fetch) async throws -> HubPlan {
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
        for path in ImportInspector.textsToRead(files: sizes) {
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
        let folder = listing.location.folder
        let modelPath = folder.isEmpty ? plan.modelFile : folder + "/" + plan.modelFile
        return HubPlan(plan: plan, texts: texts.filter { plan.files.contains($0.key) },
                       downloads: plan.files.compactMap { files[$0] },
                       origin: listing.location.repo + "@" + modelPath)
    }

    /// Kokoro/VoxCPM2/ZONOS repos whose files can't be imported: say the model is already in the app.
    static func builtInFamilyIfRefused(_ problem: ImportProblem, repo: String) -> String? {
        switch problem {
        case .pytorch, .gguf, .coreML, .bareSafetensors, .unrecognized, .notPiperONNX, .zonosFormat:
            return ImportInspector.builtInFamily(repo)
        default:
            return nil
        }
    }

    /// GET with the status checked. Hugging Face sometimes answers 429 or 5xx for a moment: one retry.
    static func get(_ url: URL, fetch: Fetch) async throws -> Data {
        for attempt in 0..<2 {
            let (data, status) = try await guarded { try await fetch(url) }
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
