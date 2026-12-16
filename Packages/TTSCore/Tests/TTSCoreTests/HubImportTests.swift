import Foundation
import XCTest
@testable import TTSCore

final class HubImportTests: XCTestCase {
    // MARK: First look

    private let piperRepo: [String: Int64] = [
        "README.md": 1,
        "en/en_US/amy/low/en_US-amy-low.onnx": 63_000_000, "en/en_US/amy/low/en_US-amy-low.onnx.json": 5000,
        "en/en_US/amy/medium/en_US-amy-medium.onnx": 63_000_000, "en/en_US/amy/medium/en_US-amy-medium.onnx.json": 5000,
        "en/en_US/amy/medium/MODEL_CARD": 300, "en/en_US/amy/medium/samples/speaker_0.mp3": 9,
        "en/en_US/ryan/high/en_US-ryan-high.onnx": 120_000_000, "en/en_US/ryan/high/en_US-ryan-high.onnx.json": 5000,
        "en/en_US/ryan/low/en_US-ryan-low.onnx": 63_000_000, "en/en_US/ryan/low/en_US-ryan-low.onnx.json": 5000,
        "en/en_GB/alan/medium/en_GB-alan-medium.onnx": 63_000_000, "en/en_GB/alan/medium/en_GB-alan-medium.onnx.json": 5000,
        "de/de_DE/thorsten/high/de_DE-thorsten-high.onnx": 1, "de/de_DE/thorsten/high/de_DE-thorsten-high.onnx.json": 1,
    ]

    func testFolderOfVoicesBecomesEnglishChoicesWithBestQuality() {
        guard case .choose(let choices) = ImportInspector.firstStep(files: piperRepo, repo: "rhasspy/piper-voices") else {
            return XCTFail("expected choices")
        }
        XCTAssertEqual(choices.map(\.name), ["Alan", "Amy", "Ryan"])
        XCTAssertEqual(choices.first { $0.name == "Ryan" }?.modelFile, "en/en_US/ryan/high/en_US-ryan-high.onnx")
        XCTAssertEqual(choices.first { $0.name == "Amy" }?.files,
                       ["en/en_US/amy/medium/en_US-amy-medium.onnx", "en/en_US/amy/medium/en_US-amy-medium.onnx.json"])
        XCTAssertEqual(choices.first { $0.name == "Alan" }?.detail, "British English · medium quality · 63 MB")
    }

    func testOneVoiceInSeveralQualitiesIsPickedAutomatically() {
        let ryan = piperRepo.filter { $0.key.contains("/ryan/") }
        XCTAssertEqual(ImportInspector.firstStep(files: ryan),
                       .use(["en/en_US/ryan/high/en_US-ryan-high.onnx", "en/en_US/ryan/high/en_US-ryan-high.onnx.json"]))
    }

    func testOnlyOtherLanguages() {
        let german = piperRepo.filter { $0.key.hasPrefix("de/") }
        XCTAssertEqual(ImportInspector.firstStep(files: german), .problem(.notEnglish("German")))
    }

    func testFullPrecisionPreferredOverInt8() {
        let files: [String: Int64] = ["v/en_US-amy-low.onnx": 60, "v/en_US-amy-low.int8.onnx": 20, "v/tokens.txt": 1]
        guard case .use(let paths) = ImportInspector.firstStep(files: files) else { return XCTFail() }
        XCTAssertEqual(paths, ["v/en_US-amy-low.onnx", "v/tokens.txt"])
    }

    func testBuiltInModelsAreNamed() {
        XCTAssertEqual(ImportInspector.firstStep(files: ["kokoro-v1_0.pth": 1, "config.json": 1], repo: "hexgrad/Kokoro-82M"),
                       .problem(.alreadyInApp("Kokoro")))
        XCTAssertEqual(ImportInspector.firstStep(files: ["onnx/model.onnx": 1, "onnx/model_q4.onnx": 1], repo: "onnx-community/Kokoro-82M-v1.0-ONNX"),
                       .problem(.alreadyInApp("Kokoro")))
        XCTAssertEqual(ImportInspector.firstStep(files: ["model.safetensors": 1, "config.json": 1], repo: "openbmb/VoxCPM2"),
                       .problem(.alreadyInApp("VoxCPM2")))
        // A ZONOS fine-tune made for the app still goes ahead.
        let tune: [String: Int64] = ["config.json": 1, "lm/model.safetensors": 1, "codec/model.safetensors": 1, "tokenizer.json": 1]
        guard case .use = ImportInspector.firstStep(files: tune, repo: "someone/zonos3-mini-narrator-swift") else { return XCTFail() }
    }

    func testOtherOnnxWithConfigIsNotAPiperVoice() {
        let r = ImportInspector.inspect(files: ["kitten_tts_nano_v0_2.onnx": 1, "config.json": 1, "voices.npz": 1]) { _ in
            #"{"type":"ONNX1","model_file":"kitten_tts_nano_v0_2.onnx"}"#
        }
        XCTAssertEqual(r, .failure(.notPiperONNX))
    }

    func testTextsToReadSkipsEverythingButSettings() {
        let files: [String: Int64] = ["a/config.json": 10, "config.json": 10, "v.onnx.json": 10, "tokenizer.json": 10,
                                      "huge/config.json": 9_000_000, "v.onnx": 100]
        XCTAssertEqual(ImportInspector.textsToRead(files: files), ["config.json", "v.onnx.json", "a/config.json"])
    }

    // MARK: Hugging Face

    private func listingJSON(_ files: [String: Int64], gated: String = "false") -> Data {
        let siblings = files.map { #"{"rfilename":"\#($0.key)","size":\#($0.value)}"# }.joined(separator: ",")
        return Data(#"{"gated":\#(gated),"siblings":[\#(siblings)]}"#.utf8)
    }

    private let piperJSON = #"{"audio":{"sample_rate":22050,"quality":"medium"},"espeak":{"voice":"en-us"},"dataset":"reza_ibrahim","language":{"family":"en","name_english":"English"},"phoneme_id_map":{"_":[0],"a":[14]}}"#

    func testPlanFromAFolderLink() async throws {
        let location = HFLocation.parse("https://huggingface.co/rhasspy/piper-voices/tree/main/en/en_US/reza_ibrahim")!
        let repoFiles: [String: Int64] = ["en/en_US/reza_ibrahim/medium/en_US-reza_ibrahim-medium.onnx": 64_000_000,
                                          "en/en_US/reza_ibrahim/medium/en_US-reza_ibrahim-medium.onnx.json": 5000,
                                          "en/en_US/amy/medium/en_US-amy-medium.onnx": 1]
        let json = piperJSON
        let listing = try await HubImporter.listing(for: location) { url in
            url.path.hasPrefix("/api/") ? (self.listingJSON(repoFiles), 200) : (Data(json.utf8), 200)
        }
        XCTAssertEqual(listing.files.count, 2)
        guard case .use(let paths) = ImportInspector.firstStep(files: listing.sizes, repo: location.repo) else { return XCTFail() }
        let hub = try await HubImporter.plan(listing, paths: paths) { _ in (Data(json.utf8), 200) }
        XCTAssertEqual(hub.plan.name, "Reza Ibrahim (medium)")
        XCTAssertEqual(hub.origin, "rhasspy/piper-voices@en/en_US/reza_ibrahim/medium/en_US-reza_ibrahim-medium.onnx")
        XCTAssertEqual(hub.downloads.count, 2)
        XCTAssertEqual(Array(hub.texts.keys), ["medium/en_US-reza_ibrahim-medium.onnx.json"])
    }

    func testErrorsInPlainWords() async {
        let location = HFLocation.parse("someone/thing")!
        for (status, expected) in [(401, ImportProblem.notFound), (404, .notFound), (403, .gated), (500, .busy)] {
            do {
                _ = try await HubImporter.listing(for: location) { _ in (Data(), status) }
                XCTFail("expected \(expected)")
            } catch {
                XCTAssertEqual(error as? ImportProblem, expected)
            }
        }
        do {
            _ = try await HubImporter.listing(for: location) { _ in throw URLError(.notConnectedToInternet) }
            XCTFail()
        } catch {
            XCTAssertEqual(error as? ImportProblem, .offline)
        }
        // A folder that isn't in the repo.
        let folder = HFLocation.parse("https://huggingface.co/someone/thing/tree/main/nope")!
        do {
            _ = try await HubImporter.listing(for: folder) { _ in (self.listingJSON(["a.onnx": 1]), 200) }
            XCTFail()
        } catch {
            XCTAssertEqual(error as? ImportProblem, .notFound)
        }
    }

    func testBusyIsRetriedOnce() async throws {
        let calls = Counter()
        let listing = try await HubImporter.listing(for: HFLocation.parse("a/b")!) { _ in
            await calls.add() == 1 ? (Data(), 429) : (self.listingJSON(["x.onnx": 1, "x.onnx.json": 1]), 200)
        }
        XCTAssertEqual(listing.files.count, 2)
    }

    func testGatedRepos() async throws {
        let location = HFLocation.parse("someone/gated-voice")!
        let voice = try await HubImporter.listing(for: location) { _ in
            (self.listingJSON(["v.onnx": 1, "v.onnx.json": 1], gated: "\"auto\""), 200)
        }
        XCTAssertTrue(voice.gated)
        do { _ = try await HubImporter.plan(voice, paths: ["v.onnx", "v.onnx.json"]) { _ in (Data(), 403) }; XCTFail() } catch {
            XCTAssertEqual(error as? ImportProblem, .gated)
        }
        // Gated and unusable anyway: the real reason wins.
        let big = HubListing(location: location, files: ["model.pth": RemoteFile(path: "model.pth", size: 1, sha256: nil,
                                                                                  url: URL(string: "https://x")!)], gated: true)
        do { _ = try await HubImporter.plan(big, paths: ["model.pth"]) { _ in (Data(), 403) }; XCTFail() } catch {
            XCTAssertEqual(error as? ImportProblem, .pytorch)
        }
    }

    func testBuiltInZonosIsNotDownloadedTwice() async throws {
        let files: [String: Int64] = ["config.json": 1, "lm/model.safetensors": 1, "codec/model.safetensors": 1, "tokenizer.json": 1]
        let config = #"{"format":"zonos3-mlx-swift/1","files":{"lm/model.safetensors":{},"codec/model.safetensors":{}}}"#
        let fetch: HubImporter.Fetch = { url in url.path.hasPrefix("/api/") ? (self.listingJSON(files), 200) : (Data(config.utf8), 200) }
        let builtIn = try await HubImporter.listing(for: HFLocation.parse("HydroLabs/ZONOS3-Mini-swift-q8")!, fetch: fetch)
        do { _ = try await HubImporter.plan(builtIn, paths: Array(files.keys), fetch: fetch); XCTFail() } catch {
            XCTAssertEqual(error as? ImportProblem, .alreadyInApp("ZONOS3-Mini"))
        }
        let tune = try await HubImporter.listing(for: HFLocation.parse("someone/narrator-zonos-swift")!, fetch: fetch)
        let plan = try await HubImporter.plan(tune, paths: Array(files.keys), fetch: fetch).plan
        XCTAssertEqual(plan.name, "narrator-zonos-swift")
    }

    func testIsGated() {
        XCTAssertTrue(RemoteSource.isGated(listing: Data(#"{"gated":"manual"}"#.utf8)))
        XCTAssertFalse(RemoteSource.isGated(listing: Data(#"{"gated":false}"#.utf8)))
        XCTAssertFalse(RemoteSource.isGated(listing: Data(#"{}"#.utf8)))
    }
}

private actor Counter {
    var n = 0
    func add() -> Int { n += 1; return n }
}

final class PiperWordsTests: XCTestCase {
    private let known: Set<String> = ["my", "friend", "posted", "a", "about", "mr", "beast", "chat", "phone", "i",
                                      "g", "p", "t", "u", "on", "youtube", "it's", "model", "and"]

    func testRespell() {
        let (text, unknown) = PiperWords.respell("My friend Zendaya posted a TikTok about MrBeast, ChatGPT and my GPU. It's Zendaya's iPhone.",
                                                 known: { self.known.contains($0) })
        XCTAssertEqual(text, "My friend Zendaya posted a Tik Tok about Mr Beast, Chat G P T and my G P U. It's Zendaya's i Phone.")
        XCTAssertEqual(unknown, ["zendaya", "tik", "tok", "zendaya's"])
    }

    func testCamelParts() {
        XCTAssertEqual(PiperWords.camelParts("GPTModel"), ["GPT", "Model"])
        XCTAssertEqual(PiperWords.camelParts("YouTube"), ["You", "Tube"])
        XCTAssertEqual(PiperWords.camelParts("hello"), ["hello"])
        XCTAssertEqual(PiperWords.camelParts("NASA"), ["NASA"])
    }

    func testKokoroSoundsToLexiconStyle() {
        // Checked against the shared lexicon's own entries for these words.
        XCTAssertEqual(PiperWords.lexiconPhones(fromKokoro: "jˈɛstəɹdˌA"), "jˈ ɛ s t ɚ dˌ e ɪ")   // yesterday
        XCTAssertEqual(PiperWords.lexiconPhones(fromKokoro: "ˈOʃən"), "ˈ o ʊ ʃ ə n")              // ocean
        XCTAssertEqual(PiperWords.lexiconPhones(fromKokoro: "ʧˈɜɹʧ"), "t ʃˈ ɜː t ʃ")              // church
        XCTAssertEqual(PiperWords.lexiconPhones(fromKokoro: "fˈɔɹ"), "fˈ oː ɹ")                    // four
        XCTAssertEqual(PiperWords.lexiconPhones(fromKokoro: "kˈɑɹ"), "kˈ ɑː ɹ")                    // car
        XCTAssertEqual(PiperWords.lexiconPhones(fromKokoro: "mjˈuzɪk"), "m jˈ uː z ɪ k")           // music
        XCTAssertEqual(PiperWords.lexiconPhones(fromKokoro: "wˈɔɾəɹ"), "wˈ ɔː ɾ ɚ")                // water
        XCTAssertEqual(PiperWords.lexiconPhones(fromKokoro: "hˈæpi"), "hˈ æ p i")                  // happy
        XCTAssertEqual(PiperWords.lexiconLine(word: "Zendaya", kokoro: "zɛndˈAə"), "zendaya || z ɛ n dˈ e ɪ ə")
        XCTAssertNil(PiperWords.lexiconPhones(fromKokoro: "ˈ"))
    }

    func testLexiconWords() {
        XCTAssertEqual(PiperWords.lexiconWords("hello || h ə lˈ o ʊ\nIt's || ɪ t s\n# note\n"), ["hello", "it's"])
    }
}

final class ImportSafetyTests: XCTestCase {
    func testSafePaths() {
        XCTAssertTrue(ImportPaths.isSafeRelative("en/amy/model.onnx"))
        XCTAssertTrue(ImportPaths.isSafeRelative("model.onnx.json"))
        for bad in ["", "/etc/passwd", "../x", "a/../../b", "a/./b", "a//b", "a/", "~/x", "a\\b", "a\nb", "..", "."] {
            XCTAssertFalse(ImportPaths.isSafeRelative(bad), bad)
        }
    }

    func testLinksThatCouldBreakAddressesAreRefused() {
        XCTAssertNil(HFLocation.parse("huggingface.co/a/b/tree/my branch/x"))
        XCTAssertNil(HFLocation.parse("huggingface.co/a/b/tree/main/../../x"))
        XCTAssertNil(HFLocation.parse("huggingface.co/ünï/b"))
        XCTAssertNil(HFLocation.parse("huggingface.co/../b"))
        XCTAssertEqual(HFLocation.parse("https://huggingface.co/rhasspy/piper-voices/tree/main/en/en_US/amy/medium")?.folder,
                       "en/en_US/amy/medium")
        XCTAssertEqual(HFLocation.parse("hf.co/a/b")?.repo, "a/b")
    }
}

final class LexiconLineSafetyTests: XCTestCase {
    func testOnlyPlainWordsBecomeLines() {
        XCTAssertNil(PiperWords.lexiconLine(word: "two words", kokoro: "tˈu"))
        XCTAssertNil(PiperWords.lexiconLine(word: "a\nb", kokoro: "tˈu"))
        XCTAssertNil(PiperWords.lexiconLine(word: "a|b", kokoro: "tˈu"))
        XCTAssertNotNil(PiperWords.lexiconLine(word: "Zendaya", kokoro: "zɛndˈAə"))
    }
}
