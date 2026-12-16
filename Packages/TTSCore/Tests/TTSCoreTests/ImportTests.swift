import Foundation
import XCTest
@testable import TTSCore

final class ImportTests: XCTestCase {
    private let piperJSON = """
    {"audio":{"sample_rate":22050,"quality":"medium"},"espeak":{"voice":"en-us"},"phoneme_type":"espeak",
     "num_speakers":1,"dataset":"amy","language":{"family":"en","name_english":"English","code":"en_US"},
     "vowel_clusters":[["a","ɪ"],["e","ɪ"]],
     "phoneme_id_map":{"_":[0],"^":[1],"$":[2]," ":[3],"a":[14],"ɪ":[74],"e":[18],"t":[32],"aɪ":[161],"eɪ":[163]}}
    """

    private func inspect(_ files: [String: Int64], texts: [String: String] = [:]) -> Result<ImportPlan, ImportProblem> {
        ImportInspector.inspect(files: files) { texts[$0] }
    }

    // MARK: Recognizing files

    func testRawPiperVoice() throws {
        let r = inspect(["en_US-amy-medium.onnx": 63_000_000, "en_US-amy-medium.onnx.json": 6000, "MODEL_CARD": 300],
                        texts: ["en_US-amy-medium.onnx.json": piperJSON])
        let plan = try r.get()
        XCTAssertEqual(plan.kind, .piper)
        XCTAssertEqual(plan.name, "Amy (medium)")
        XCTAssertEqual(plan.sampleRate, 22050)
        XCTAssertEqual(plan.files, ["en_US-amy-medium.onnx", "en_US-amy-medium.onnx.json"])
        XCTAssertEqual(plan.piperConfigFile, "en_US-amy-medium.onnx.json")
    }

    func testConvertedSherpaVoiceSkipsEspeakData() throws {
        let plan = try inspect(["vits/en_US-amy-low.onnx": 60, "vits/tokens.txt": 2, "vits/espeak-ng-data/en_dict": 9,
                                "vits/espeak-ng-data/phontab": 9]).get()
        XCTAssertEqual(plan.files, ["vits/en_US-amy-low.onnx", "vits/tokens.txt"])
        XCTAssertEqual(plan.tokensFile, "vits/tokens.txt")
        XCTAssertNil(plan.piperConfigFile)
    }

    func testNonEnglishPiperIsRefused() {
        let json = piperJSON.replacingOccurrences(of: "\"family\":\"en\",\"name_english\":\"English\"",
                                                  with: "\"family\":\"de\",\"name_english\":\"German\"")
        XCTAssertEqual(inspect(["de.onnx": 1, "de.onnx.json": 1], texts: ["de.onnx.json": json]), .failure(.notEnglish("German")))
    }

    func testSeveralVoices() {
        XCTAssertEqual(inspect(["a/x.onnx": 1, "b/y.onnx": 1, "a/x.onnx.json": 1, "b/y.onnx.json": 1]), .failure(.severalVoices(2)))
        // Several .onnx files that aren't voices (Kokoro ONNX exports) aren't "several voices".
        XCTAssertEqual(inspect(["onnx/model.onnx": 1, "onnx/model_fp16.onnx": 1, "config.json": 1]), .failure(.notPiperONNX))
    }

    func testFormatsThatCantRun() {
        XCTAssertEqual(inspect(["model.pth": 1]), .failure(.pytorch))
        XCTAssertEqual(inspect(["pytorch_model.bin": 1, "config.json": 1], texts: ["config.json": "{}"]), .failure(.pytorch))
        XCTAssertEqual(inspect(["tts-q8.gguf": 1]), .failure(.gguf))
        XCTAssertEqual(inspect(["Voice.mlpackage/Data/model.mlmodel": 1]), .failure(.coreML))
        XCTAssertEqual(inspect(["model.safetensors": 1, "config.json": 1], texts: ["config.json": "{\"model_type\":\"x\"}"]),
                       .failure(.bareSafetensors))
        XCTAssertEqual(inspect(["README.md": 1, ".gitattributes": 1]), .failure(.empty))
    }

    func testZonosFolder() throws {
        let config = #"{"format":"zonos3-mlx-swift/1","files":{"lm/model.safetensors":{},"codec/model.safetensors":{},"speaker_encoder/model.safetensors":{}}}"#
        var files: [String: Int64] = ["my-tune/config.json": 9, "my-tune/lm/model.safetensors": 1_000,
                                      "my-tune/codec/model.safetensors": 400, "my-tune/speaker_encoder/model.safetensors": 40,
                                      "my-tune/tokenizer.json": 5, "my-tune/voices.json": 3]
        let plan = try inspect(files, texts: ["my-tune/config.json": config]).get()
        XCTAssertEqual(plan.kind, .zonos3)
        XCTAssertEqual(plan.name, "my-tune")
        XCTAssertEqual(plan.bytes, 1_457)
        XCTAssertTrue(plan.files.contains("my-tune/voices.json"))
        files["my-tune/codec/model.safetensors"] = nil
        XCTAssertEqual(inspect(files, texts: ["my-tune/config.json": config]), .failure(.zonosFilesMissing(["codec/model.safetensors"])))
    }

    func testTooLarge() {
        XCTAssertEqual(inspect(["v.onnx": ImportInspector.maxBytes + 1, "tokens.txt": 1]),
                       .failure(.tooLarge(ImportInspector.maxBytes + 2)))
    }

    // MARK: Piper conversion

    func testTokensUseStandInsForSoundPairs() throws {
        let config = try PiperConfig(json: Data(piperJSON.utf8))
        let tokens = PiperConversion.tokens(config).split(separator: "\n").map(String.init)
        XCTAssertEqual(tokens.first, "_ 0")
        XCTAssertTrue(tokens.contains("  3"))           // the space token
        XCTAssertTrue(tokens.contains("\u{E000} 161"))  // "aɪ" (sorted first)
        XCTAssertTrue(tokens.contains("\u{E001} 163"))  // "eɪ"
        XCTAssertTrue(tokens.allSatisfy { $0.split(separator: " ", omittingEmptySubsequences: false).first!.unicodeScalars.count <= 1 })
        XCTAssertTrue(PiperConversion.needsOwnLexicon(config))
    }

    func testLexiconJoinsPairs() throws {
        let config = try PiperConfig(json: Data(piperJSON.utf8))
        let shared = "# header\nright || ɹ ˈ a ɪ t\nday || d ˈ e ɪ\nat || ˈ æ t"
        let out = PiperConversion.lexicon(shared, for: config).split(separator: "\n").map(String.init)
        XCTAssertEqual(out[0], "# header")
        XCTAssertEqual(out[1], "right || ɹ ˈ \u{E000} t")
        XCTAssertEqual(out[2], "day || d ˈ \u{E001}")
        XCTAssertEqual(out[3], "at || ˈ æ t")
    }

    func testOldVoiceUsesSharedLexicon() throws {
        let json = piperJSON.replacingOccurrences(of: #""vowel_clusters":[["a","ɪ"],["e","ɪ"]],"#, with: "")
            .replacingOccurrences(of: #","aɪ":[161],"eɪ":[163]"#, with: "")
        XCTAssertFalse(PiperConversion.needsOwnLexicon(try PiperConfig(json: Data(json.utf8))))
    }

    func testMetadataPatchIsValidProtobuf() {
        let patch = PiperConversion.metadataPatch([("sample_rate", "22050")])
        // tag 0x72 (field 14, length-delimited), entry length, key (field 1), value (field 2)
        XCTAssertEqual(Array(patch), [0x72, 20, 0x0A, 11] + Array("sample_rate".utf8) + [0x12, 5] + Array("22050".utf8))
        var long = Data()
        PiperConversion.appendVarint(300, to: &long)
        XCTAssertEqual(Array(long), [0xAC, 0x02])
    }

    func testConvertWritesFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = dir.appendingPathComponent("v.onnx"), config = dir.appendingPathComponent("v.onnx.json")
        let lexicon = dir.appendingPathComponent("shared.txt")
        try Data([1, 2, 3]).write(to: model)
        try piperJSON.write(to: config, atomically: true, encoding: .utf8)
        try "right || ɹ ˈ a ɪ t".write(to: lexicon, atomically: true, encoding: .utf8)
        let result = try PiperConversion.convert(model: model, config: config, sharedLexicon: lexicon)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.tokens.path))
        XCTAssertEqual(result.lexicon?.lastPathComponent, "lexicon.txt")
        let bytes = try Data(contentsOf: model)
        XCTAssertEqual(Array(bytes.prefix(4)), [1, 2, 3, 0x72])
    }

    // MARK: Hugging Face links

    func testLinks() {
        XCTAssertEqual(HFLocation.parse("HydroLabs/ZONOS3-Mini-swift-q8"),
                       HFLocation(repo: "HydroLabs/ZONOS3-Mini-swift-q8", revision: "main", folder: ""))
        XCTAssertEqual(HFLocation.parse("https://huggingface.co/rhasspy/piper-voices/tree/main/en/en_US/amy/medium"),
                       HFLocation(repo: "rhasspy/piper-voices", revision: "main", folder: "en/en_US/amy/medium"))
        XCTAssertEqual(HFLocation.parse("huggingface.co/rhasspy/piper-voices/blob/v1.0.0/en/en_US/amy/low/en_US-amy-low.onnx?download=true"),
                       HFLocation(repo: "rhasspy/piper-voices", revision: "v1.0.0", folder: "en/en_US/amy/low"))
        XCTAssertEqual(HFLocation.parse("https://hf.co/a/b"), HFLocation(repo: "a/b", revision: "main", folder: ""))
        XCTAssertNil(HFLocation.parse("https://huggingface.co/datasets/a/b"))
        XCTAssertNil(HFLocation.parse("hello"))
        XCTAssertNil(HFLocation.parse("https://huggingface.co/a/b/discussions"))
        XCTAssertEqual(HFLocation.parse("rhasspy/piper-voices/tree/main/en/en_US/amy/medium")?.source.patterns,
                       ["en/en_US/amy/medium/*"])
    }

    // MARK: Custom voices

    func testCustomVoices() throws {
        let good = CustomVoice(name: "Mum", embedding: Array(repeating: 0.1, count: 192))
        XCTAssertTrue(good.isValid)
        XCTAssertTrue(good.id.hasPrefix(CustomVoice.idPrefix))
        XCTAssertFalse(CustomVoice(name: "x", embedding: Array(repeating: 0, count: 192)).isValid)
        XCTAssertFalse(CustomVoice(name: "x", embedding: [1, 2]).isValid)
        // Voices saved by earlier builds (voice print only) still load.
        let old = #"{"voices":[{"id":"custom-a","name":"Mum","createdAt":0,"embedding":[\#(Array(repeating: "0.1", count: 192).joined(separator: ","))]}]}"#
        let oldLibrary = try? JSONDecoder().decode(CustomVoiceLibrary.self, from: Data(old.utf8))
        XCTAssertEqual(oldLibrary?.voices.first?.hasVoicePrint, true)
        XCTAssertNil(oldLibrary?.voices.first?.recordingFile)
        XCTAssertNotNil(CustomVoice.lengthProblem(seconds: 3))
        XCTAssertNotNil(CustomVoice.lengthProblem(seconds: 9))
        // A voice made before ZONOS3-Mini was downloaded: the recording alone (VoxCPM2).
        let recordingOnly = CustomVoice(name: "Me", recordingFile: "custom-1.wav", transcript: "Hi, this is my voice.")
        XCTAssertTrue(recordingOnly.isValid)
        XCTAssertFalse(recordingOnly.hasVoicePrint)
        XCTAssertTrue(recordingOnly.hasRecording)
        XCTAssertTrue(CustomVoice.recordingHint(seconds: 4).contains("10 seconds"))
        XCTAssertTrue(CustomVoice.recordingHint(seconds: 24).contains("Tap Stop"))
        XCTAssertNil(CustomVoice.lengthProblem(seconds: 20))

        let lib = CustomVoiceLibrary(voices: [good])
        XCTAssertEqual(lib.uniqueName("Mum"), "Mum 2")
        XCTAssertEqual(lib.uniqueName("  "), "My voice")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "/voices.json")
        try lib.save(to: url)
        XCTAssertEqual(CustomVoiceLibrary.load(from: url), lib)
    }
}
