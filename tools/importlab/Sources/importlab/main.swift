// Runs the app's import steps (TTSCore HubImporter + ImportInspector + PiperConversion) on real links.
// importlab <link> [pick-name] [--download <dir>]
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import TTSCore

let args = CommandLine.arguments
if args.count > 1, args[1] == "words" { do { try runWords(Array(args.dropFirst(2))) } catch { print(error) }; exit(0) }
let link = args[1]
let pick = args.count > 2 && !args[2].hasPrefix("--") ? args[2] : nil
/// The shared English word list (AppConfig.piperLexiconURL), needed by --download.
let lexicon = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LEXICON"] ?? "lexicon-en-us.txt")
let downloadDir = args.firstIndex(of: "--download").map { URL(fileURLWithPath: args[$0 + 1]) }

/// GET, following redirects, with an optional byte range. Off Apple platforms this goes through curl: Foundation there
/// breaks the "%2F" in Hugging Face's redirects and answers 404 for every file in a subfolder.
func get(_ url: URL, range: Range<Int64>? = nil, to target: URL? = nil) async throws -> (Data, Int) {
    #if canImport(Darwin)
    var request = URLRequest(url: url)
    if let range { request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range") }
    let (data, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    if let target { try data.write(to: target) }
    #else
    let file = target ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { if target == nil { try? FileManager.default.removeItem(at: file) } }
    let curl = Process(), out = Pipe()
    curl.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
    curl.arguments = ["-sL", "-o", file.path, "-w", "%{http_code}"]
        + (range.map { ["-r", "\($0.lowerBound)-\($0.upperBound - 1)"] } ?? []) + [url.absoluteString]
    curl.standardOutput = out
    try curl.run()
    let status = Int(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)) ?? 0
    curl.waitUntilExit()
    let data = target == nil ? (try? Data(contentsOf: file)) ?? Data() : Data()
    #endif
    if ProcessInfo.processInfo.environment["DEBUG"] != nil { print("  GET \(status) \(range.map { "\($0) " } ?? "")\(url)") }
    return (data, status)
}

let fetch: HubImporter.Fetch = { try await get($0) }
let part: HubImporter.FetchPart = { try await get($0, range: $1) }
/// What the app has engines for (EngineRegistry.canRunImports).
let kinds: Set<ImportKind> = [.piper]

func download(_ url: URL, to target: URL) async throws {
    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard try await get(url, to: target).1 == 200 else { throw ImportProblem.busy }
}

func run() async -> Int32 {
    guard let location = HFLocation.parse(link) else { print("RESULT problem: \(HFLocation.problem(with: link).message)"); return 1 }
    do {
        let listing = try await HubImporter.listing(for: location, fetch: fetch)
        var paths: [String]
        switch try await HubImporter.firstStep(listing, kinds: kinds, part: part, fetch: fetch) {
        case .problem(let p): print("RESULT problem: \(p.message)"); return 1
        case .use(let p): paths = p
        case .choose(let choices):
            print("CHOICES \(choices.count): " + choices.map { "\($0.name) [\($0.detail)]" }.joined(separator: "; "))
            guard let chosen = choices.first(where: { $0.name.lowercased() == pick?.lowercased() }) ?? choices.first else { return 1 }
            print("  picked \(chosen.name)")
            paths = chosen.files
        }
        let hub = try await HubImporter.plan(listing, paths: paths, kinds: kinds, part: part, fetch: fetch)
        let p = hub.plan
        print("RESULT ok: \(p.kind) \"\(p.name)\" \(p.sampleRate) Hz, \(p.speakers) speaker(s), \(SizeFormatter.string(fromBytes: p.bytes)), files \(p.files), origin \(hub.origin)")
        guard let dir = downloadDir else { return 0 }
        try? FileManager.default.removeItem(at: dir)
        let root = p.kind == .piper ? (p.modelFile as NSString).deletingLastPathComponent : ""
        func strip(_ path: String) -> String { root.isEmpty ? path : String(path.dropFirst(root.count + 1)) }
        for file in hub.downloads {
            let rel = String(file.path.dropFirst(location.folder.isEmpty ? 0 : location.folder.count + 1))
            let target = dir.appendingPathComponent(strip(rel))
            if let text = hub.texts[rel] {
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try text.write(to: target, atomically: true, encoding: .utf8)
            } else {
                try await download(file.url, to: target)
            }
        }
        var tokens = dir.appendingPathComponent(p.tokensFile.map(strip) ?? "tokens.txt")
        if p.kind == .piper, let config = p.piperConfigFile {
            let r = try PiperConversion.convert(model: dir.appendingPathComponent(strip(p.modelFile)),
                                                config: dir.appendingPathComponent(strip(config)),
                                                sharedLexicon: lexicon)
            tokens = r.tokens
            print("CONVERTED tokens=\(r.tokens.lastPathComponent) lexicon=\(r.lexicon?.lastPathComponent ?? "shared")")
        }
        if p.kind == .piper {
            let model = dir.appendingPathComponent(strip(p.modelFile))
            try PiperFileCheck.prepare(model: model, tokens: tokens)
            try PiperFileCheck.requireEnglish(model: model, tokens: tokens)
        }
        print("MODEL \(dir.appendingPathComponent(strip(p.modelFile)).path)")
        return 0
    } catch let p as ImportProblem {
        print("RESULT problem: \(p.message)"); return 1
    } catch {
        print("RESULT error: \(error)"); return 1
    }
}
exit(await run())
