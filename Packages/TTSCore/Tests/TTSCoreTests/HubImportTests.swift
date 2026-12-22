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

    private let piperJSON = #"{"audio":{"sample_rate":22050,"quality":"medium"},"espeak":{"voice":"en-us"},"dataset":"reza_ibrahim","language":{"family":"en","name_english":"English"},"phoneme_id_map":\#(FakePiper.soundMap)}"#

    func testPlanFromAFolderLink() async throws {
        let location = HFLocation.parse("https://huggingface.co/rhasspy/piper-voices/tree/main/en/en_US/reza_ibrahim")!
        let repoFiles: [String: Int64] = ["en/en_US/reza_ibrahim/medium/en_US-reza_ibrahim-medium.onnx": Int64(FakePiper.model().count),
                                          "en/en_US/reza_ibrahim/medium/en_US-reza_ibrahim-medium.onnx.json": 5000,
                                          "en/en_US/amy/medium/en_US-amy-medium.onnx": 1]
        let json = piperJSON
        let listing = try await HubImporter.listing(for: location) { url in
            url.path.hasPrefix("/api/") ? (self.listingJSON(repoFiles), 200) : (Data(json.utf8), 200)
        }
        XCTAssertEqual(listing.files.count, 2)
        guard case .use(let paths) = ImportInspector.firstStep(files: listing.sizes, repo: location.repo) else { return XCTFail() }
        let hub = try await HubImporter.plan(listing, paths: paths, part: FakePiper.part()) { _ in (Data(json.utf8), 200) }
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
        do { _ = try await HubImporter.plan(voice, paths: ["v.onnx", "v.onnx.json"], part: FakePiper.part()) { _ in (Data(), 403) }; XCTFail() } catch {
            XCTAssertEqual(error as? ImportProblem, .gated)
        }
        // Gated and unusable anyway: the real reason wins.
        let big = HubListing(location: location, files: ["model.pth": RemoteFile(path: "model.pth", size: 1, sha256: nil,
                                                                                  url: URL(string: "https://x")!)], gated: true)
        do { _ = try await HubImporter.plan(big, paths: ["model.pth"], part: FakePiper.part()) { _ in (Data(), 403) }; XCTFail() } catch {
            XCTAssertEqual(error as? ImportProblem, .pytorch)
        }
    }

    func testBuiltInZonosIsNotDownloadedTwice() async throws {
        let files: [String: Int64] = ["config.json": 1, "lm/model.safetensors": 1, "codec/model.safetensors": 1, "tokenizer.json": 1]
        let config = #"{"format":"zonos3-mlx-swift/1","files":{"lm/model.safetensors":{},"codec/model.safetensors":{}}}"#
        let fetch: HubImporter.Fetch = { url in url.path.hasPrefix("/api/") ? (self.listingJSON(files), 200) : (Data(config.utf8), 200) }
        let builtIn = try await HubImporter.listing(for: HFLocation.parse("HydroLabs/ZONOS3-Mini-swift-q8")!, fetch: fetch)
        do { _ = try await HubImporter.plan(builtIn, paths: Array(files.keys), part: FakePiper.part(), fetch: fetch); XCTFail() } catch {
            XCTAssertEqual(error as? ImportProblem, .alreadyInApp("ZONOS3-Mini"))
        }
        let tune = try await HubImporter.listing(for: HFLocation.parse("someone/narrator-zonos-swift")!, fetch: fetch)
        let plan = try await HubImporter.plan(tune, paths: Array(files.keys), part: FakePiper.part(), fetch: fetch).plan
        XCTAssertEqual(plan.name, "narrator-zonos-swift")
    }

    // MARK: Models that can't work are refused before the download

    /// A repo's plan or problem, with `model` behind every .onnx file and `texts` behind the small ones.
    private func outcome(_ files: [String], model: Data, texts: [String: String] = [:],
                         kinds: Set<ImportKind> = [.piper]) async -> Result<ImportStep, ImportProblem> {
        let sizes = Dictionary(uniqueKeysWithValues: files.map { ($0, Int64($0.hasSuffix(".onnx") ? model.count : 10)) })
        let fetch: HubImporter.Fetch = { url in
            if url.path.hasPrefix("/api/") { return (self.listingJSON(sizes), 200) }
            XCTAssertFalse(url.path.hasSuffix(".onnx"), "the whole model was downloaded")
            guard let text = texts[String(url.path.dropFirst("/a/b/resolve/main/".count))] else { return (Data(), 404) }
            return (Data(text.utf8), 200)
        }
        do {
            let listing = try await HubImporter.listing(for: HFLocation.parse("a/b")!, fetch: fetch)
            let step = try await HubImporter.firstStep(listing, kinds: kinds, part: FakePiper.part(model), fetch: fetch)
            if case .use(let paths) = step {
                _ = try await HubImporter.plan(listing, paths: paths, kinds: kinds, part: FakePiper.part(model), fetch: fetch)
            }
            return .success(step)
        } catch { return .failure(error as! ImportProblem) }
    }

    func testOnlyRealEnglishPiperModelsPass() async {
        let files = ["model.onnx", "tokens.txt"], tokens = ["tokens.txt": FakePiper.tokens]
        let english = [("comment", "piper"), ("language", "English"), ("voice", "en-us"), ("n_speakers", "1"), ("sample_rate", "22050")]
        func converted(_ metadata: [(String, String)], inputs: [(String, UInt8)] = FakePiper.inputs) async -> Result<ImportStep, ImportProblem> {
            await outcome(files, model: FakePiper.model(metadata, inputs: inputs), texts: tokens)
        }
        let good = await converted(english)
        XCTAssertEqual(good, .success(.use(files)))
        // Speech recognition (sherpa-onnx-paraformer-en): also an .onnx file with a tokens.txt.
        let recognizer = await converted([("model_type", "paraformer")], inputs: [("speech", 1), ("speech_lengths", 6)])
        XCTAssertEqual(recognizer, .failure(.notPiperONNX))
        // Piper in another language, with nothing in its name to say so (joehope/hr_HR-f1-medium).
        let croatian = await converted(english.filter { !["language", "voice"].contains($0.0) } + [("language", "Croatian"), ("voice", "hr")])
        XCTAssertEqual(croatian, .failure(.notEnglish("Croatian")))
        // Another kind of VITS.
        let cantonese = await converted(english.filter { $0.0 != "comment" } + [("comment", "hf")])
        XCTAssertEqual(cantonese, .failure(.notPiperONNX))
        let notAModel = await outcome(files, model: Data("<html>".utf8), texts: tokens)
        XCTAssertEqual(notAModel, .failure(.notPiperONNX))
        let fewSounds = await outcome(files, model: FakePiper.model(english), texts: ["tokens.txt": "_ 0\n^ 1\n$ 2\na 3\n"])
        XCTAssertEqual(fewSounds, .failure(.missingSounds))
    }

    func testRawVoiceIsCheckedToo() async {
        let files = ["v.onnx", "v.onnx.json"], texts = ["v.onnx.json": piperJSON]
        let good = await outcome(files, model: FakePiper.model(), texts: texts)
        XCTAssertEqual(good, .success(.use(files)))
        // Extra inputs (piper-plus): the voice engine can't give the model what it wants.
        let other = await outcome(files, model: FakePiper.model(inputs: FakePiper.inputs + [("prosody_features", 7)]), texts: texts)
        XCTAssertEqual(other, .failure(.notPiperONNX))
        let split = await outcome(files + ["v.onnx.data"], model: FakePiper.model(), texts: texts)
        XCTAssertEqual(split, .failure(.notPiperONNX))
        // A copied settings file that still says English, for a voice that learned Vietnamese sounds.
        let vietnamese = piperJSON.replacingOccurrences(of: "en-us", with: "vi")
        let mislabeled = await outcome(files, model: FakePiper.model(), texts: ["v.onnx.json": vietnamese])
        XCTAssertEqual(mislabeled, .failure(.notEnglish("Vietnamese")))
    }

    func testListOffersOnlyVoicesThatWork() async {
        let vietnamese = piperJSON.replacingOccurrences(of: #""family":"en","name_english":"English""#, with: #""family":"vi""#)
        let files = ["adam", "john", "leyen", "mattheo"].flatMap { ["\($0).onnx", "\($0).onnx.json"] }
        let texts = ["adam.onnx.json": vietnamese, "john.onnx.json": piperJSON, "leyen.onnx.json": vietnamese, "mattheo.onnx.json": piperJSON]
        guard case .success(.choose(let choices)) = await outcome(files, model: FakePiper.model(), texts: texts) else { return XCTFail() }
        XCTAssertEqual(choices.map(\.name), ["John", "Mattheo"])
        let none = await outcome(files, model: FakePiper.model(), texts: texts.mapValues { _ in vietnamese })
        XCTAssertEqual(none, .success(.problem(.notEnglish("Vietnamese"))))
    }

    func testEngineThatIsNotInTheApp() async {
        let files = ["config.json", "lm/model.safetensors", "codec/model.safetensors", "tokenizer.json"]
        let texts = ["config.json": #"{"format":"zonos3-mlx-swift/1","files":{}}"#]
        let refused = await outcome(files, model: Data(), texts: texts)
        XCTAssertEqual(refused, .failure(.engineMissing(.zonos3)))
        let allowed = await outcome(files, model: Data(), texts: texts, kinds: [.piper, .zonos3])
        XCTAssertNotNil(try? allowed.get())
    }

    /// A settings file that isn't about a voice doesn't matter, so a missing one can't turn into "Nothing was found".
    func testOtherModelsAreRefusedByName() async {
        let r = await outcome(["model.safetensors", "speech_tokenizer/config.json"], model: Data())
        XCTAssertEqual(r, .failure(.bareSafetensors))
    }

    func testVoicesInFilesAreFilteredToo() {
        let german = piperJSON.replacingOccurrences(of: #""family":"en","name_english":"English""#, with: #""family":"de","name_english":"German""#)
        let files: [String: Int64] = ["a.onnx": 1, "a.onnx.json": 1, "b.onnx": 1, "b.onnx.json": 1]
        XCTAssertEqual(ImportInspector.firstStep(files: files) { $0 == "a.onnx.json" ? german : self.piperJSON }, .use(["b.onnx", "b.onnx.json"]))
    }

    func testVoicesAllCalledModelTakeTheirFolderNames() {
        let files: [String: Int64] = ["ann/model.onnx": 1, "ann/model.onnx.json": 1, "bo/model.onnx": 1, "bo/model.onnx.json": 1]
        guard case .choose(let choices) = ImportInspector.firstStep(files: files) else { return XCTFail() }
        XCTAssertEqual(choices.map(\.name), ["Ann", "Bo"])
    }

    func testTrialTellsSpeechFromNoise() {
        let rate = 22_050
        func make(_ value: (Int) -> Float) -> [Float] { (0..<rate * 3).map(value) }
        // Syllables: a tone that swells and fades four times a second.
        XCTAssertTrue(VoiceTrial.soundsLikeSpeech(make { i in
            let t = Float(i) / Float(rate)
            return 0.3 * sin(t * 900) * max(0, sin(t * 25))
        }, sampleRate: rate))
        XCTAssertFalse(VoiceTrial.soundsLikeSpeech(make { _ in Float.random(in: -1...1) }, sampleRate: rate), "static")
        XCTAssertFalse(VoiceTrial.soundsLikeSpeech(make { sin(Float($0) * 0.05) }, sampleRate: rate), "hum")
        XCTAssertFalse(VoiceTrial.soundsLikeSpeech(make { _ in 0 }, sampleRate: rate), "silence")
        XCTAssertFalse(VoiceTrial.soundsLikeSpeech(make { _ in .nan }, sampleRate: rate))
        XCTAssertFalse(VoiceTrial.soundsLikeSpeech([], sampleRate: rate))
    }

    func testLinksThatAreNotModels() {
        for link in ["https://huggingface.co/datasets/a/b", "huggingface.co/spaces/a/b", "https://huggingface.co/collections/a/b"] {
            XCTAssertNil(HFLocation.parse(link))
            XCTAssertEqual(HFLocation.problem(with: link), .notAModelLink, link)
        }
        for link in ["https://github.com/a", "https://example.com/a", "example.com/a", "http://civitai.com/models", "hello"] {
            XCTAssertNil(HFLocation.parse(link), link)
            XCTAssertEqual(HFLocation.problem(with: link), .badLink, link)
        }
        XCTAssertEqual(HFLocation.parse("HTTPS://HuggingFace.co/rhasspy/piper-voices")?.repo, "rhasspy/piper-voices")
    }

    func testIsGated() {
        XCTAssertTrue(RemoteSource.isGated(listing: Data(#"{"gated":"manual"}"#.utf8)))
        XCTAssertFalse(RemoteSource.isGated(listing: Data(#"{"gated":false}"#.utf8)))
        XCTAssertFalse(RemoteSource.isGated(listing: Data(#"{}"#.utf8)))
    }
}

/// The outline of a Piper voice, as Hugging Face would serve it.
enum FakePiper {
    static let inputs: [(String, UInt8)] = [("input", 7), ("input_lengths", 7), ("scales", 1)]
    static let sounds = Array("_^$ abdefhijklmnopstuvwzæðŋɑɔəɚɛɜɡɪɹʃʊʌʒθˈˌː").map(String.init)
    static let soundMap = "{" + sounds.enumerated().map { "\"\($1)\":[\($0)]" }.joined(separator: ",") + "}"
    static let tokens = sounds.enumerated().map { "\($1) \($0)\n" }.joined()

    private static func field(_ number: UInt8, _ body: Data) -> Data {
        var d = Data([number << 3 | 2])
        PiperConversion.appendVarint(UInt64(body.count), to: &d)
        return d + body
    }

    static func model(_ metadata: [(String, String)] = [], inputs: [(String, UInt8)] = inputs) -> Data {
        // Weights longer than what's read from the end, full of the byte that starts an input.
        var graph = field(5, Data([1 << 3, 200, 1]) + field(8, Data("enc_p.emb.weight".utf8)) + field(9, Data(repeating: 0x5A, count: 90_000)))
        for (name, type) in inputs {
            graph += field(11, field(1, Data(name.utf8)) + field(2, field(1, Data([1 << 3, type]))))
        }
        graph += field(12, field(1, Data("output".utf8)))
        return Data([1 << 3, 8]) + field(2, Data("pytorch".utf8)) + field(7, graph) + PiperConversion.metadataPatch(metadata)
    }

    static func part(_ model: Data = model()) -> HubImporter.FetchPart {
        { _, range in (model.subdata(in: Int(range.lowerBound)..<Int(range.upperBound)), 206) }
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
