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
let downloadDir = args.firstIndex(of: "--download").map { URL(fileURLWithPath: args[$0 + 1]) }

let fetch: HubImporter.Fetch = { url in
    let (data, response) = try await URLSession.shared.data(from: url)
    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
    if ProcessInfo.processInfo.environment["DEBUG"] != nil { print("  GET \(code) \(url) -> \(response.url?.absoluteString ?? "")") }
    return (data, code)
}

func download(_ url: URL, to target: URL) async throws {
    let (data, response) = try await URLSession.shared.data(from: url)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ImportProblem.busy }
    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: target)
}

func run() async -> Int32 {
    guard let location = HFLocation.parse(link) else { print("RESULT problem: \(ImportProblem.badLink.message)"); return 1 }
    do {
        let listing = try await HubImporter.listing(for: location, fetch: fetch)
        var paths: [String]
        switch ImportInspector.firstStep(files: listing.sizes, repo: location.repo) {
        case .problem(let p): print("RESULT problem: \(p.message)"); return 1
        case .use(let p): paths = p
        case .choose(let choices):
            print("CHOICES \(choices.count): " + choices.map { "\($0.name) [\($0.detail)]" }.joined(separator: "; "))
            guard let chosen = choices.first(where: { $0.name.lowercased() == pick?.lowercased() }) ?? choices.first else { return 1 }
            print("  picked \(chosen.name)")
            paths = chosen.files
        }
        let hub = try await HubImporter.plan(listing, paths: paths, fetch: fetch)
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
        if p.kind == .piper, let config = p.piperConfigFile {
            let r = try PiperConversion.convert(model: dir.appendingPathComponent(strip(p.modelFile)),
                                                config: dir.appendingPathComponent(strip(config)),
                                                sharedLexicon: URL(fileURLWithPath: "/home/claude/piper_test/lexicon-en-us.txt"))
            print("CONVERTED tokens=\(r.tokens.lastPathComponent) lexicon=\(r.lexicon?.lastPathComponent ?? "shared")")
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
