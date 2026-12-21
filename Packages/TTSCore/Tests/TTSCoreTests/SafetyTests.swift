import Foundation
import XCTest
@testable import TTSCore

/// Damaged files and hostile imports must end in a message, not a crash or lost recordings.
final class SafetyTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: Library

    private func record(_ file: String, _ model: ModelID = .kokoro) -> GenerationRecord {
        GenerationRecord(model: model, voice: "am_adam", precision: .fp32, fileName: file, characterCount: 1, durationSeconds: 2,
                         title: "T", isComplete: true)
    }

    func testLibraryKeepsRecordingsFromModelsItDoesNotKnow() throws {
        let json = String(decoding: try LibraryIndex(records: [record("a.caf"), record("b.caf", .voxcpm2)]).encoded(), as: UTF8.self)
            .replacingOccurrences(of: "\"voxcpm2\"", with: "\"voxcpm9\"")
        let records = try LibraryIndex.decode(Data(json.utf8)).records
        XCTAssertEqual(records.map(\.fileName), ["a.caf", "b.caf"])
        XCTAssertEqual(records[1].modelLabel, "voxcpm9")
        XCTAssertEqual(records[0].modelLabel, "Kokoro")
    }

    func testLibrarySkipsOnlyTheDamagedEntry() throws {
        let good = String(decoding: try LibraryIndex(records: [record("a.caf")]).encoded(), as: UTF8.self)
        let json = good.replacingOccurrences(of: "\"records\" : [", with: "\"records\" : [ {\"title\":\"no file\"}, 5, {\"fileName\":\"../x\"},")
        XCTAssertEqual(try LibraryIndex.decode(Data(json.utf8)).records.map(\.fileName), ["a.caf"])
        XCTAssertThrowsError(try LibraryIndex.decode(Data("{".utf8)))
    }

    func testUnreadableVoiceListIsKeptAside() throws {
        let url = folder.appendingPathComponent("CustomVoices.json")
        try Data("not json".utf8).write(to: url)
        XCTAssertTrue(CustomVoiceLibrary.load(from: url).voices.isEmpty)
        try CustomVoiceLibrary(voices: [CustomVoice(name: "Mum", recordingFile: "m.wav")]).save(to: url)
        XCTAssertEqual(CustomVoiceLibrary.load(from: url).voices.map(\.name), ["Mum"])
        XCTAssertEqual(try String(contentsOf: url.appendingPathExtension("unreadable"), encoding: .utf8), "not json")
    }

    // MARK: Piper voices

    private func field(_ number: UInt8, _ body: Data) -> Data {
        var d = Data([number << 3 | 2])
        PiperConversion.appendVarint(UInt64(body.count), to: &d)
        return d + body
    }

    /// The outline of a Piper .onnx file.
    private func onnx(_ metadata: [(String, String)], inputs: [(String, UInt8)], sounds: UInt8 = 200) -> Data {
        var graph = Data()
        for (name, type) in inputs {
            let tensor = Data([1 << 3, type])
            graph += field(11, field(1, Data(name.utf8)) + field(2, field(1, tensor)))
        }
        graph += field(5, Data([1 << 3, sounds, 1]) + field(8, Data("enc_p.emb.weight".utf8)))
        return field(7, graph) + PiperConversion.metadataPatch(metadata)
    }

    private let metadata = [("comment", "piper"), ("language", "English"), ("n_speakers", "1"), ("sample_rate", "22050")]
    private let inputs: [(String, UInt8)] = [("input", 7), ("input_lengths", 7), ("scales", 1)]
    private let tokens = "_ 0\n^ 1\n$ 2\n  3\na 14\n"

    private func accepts(_ model: Data, _ list: String) throws -> Bool {
        let m = folder.appendingPathComponent("m.onnx"), t = folder.appendingPathComponent("tokens.txt")
        try model.write(to: m)
        try Data(list.utf8).write(to: t)
        return (try? PiperFileCheck.prepare(model: m, tokens: t)) != nil
    }

    func testPiperFileCheck() throws {
        XCTAssertTrue(try accepts(onnx(metadata, inputs: inputs), tokens))
        XCTAssertTrue(try accepts(onnx(metadata, inputs: inputs + [("sid", 7)]), tokens))
        for (key, value) in [("sample_rate", "0"), ("sample_rate", "x"), ("n_speakers", "2000000000"), ("n_speakers", "-3"),
                             ("comment", "melo"), ("language", ""), ("jieba", "1"), ("frontend", "characters")] {
            let changed = metadata.filter { $0.0 != key } + [(key, value)]
            XCTAssertFalse(try accepts(onnx(changed, inputs: inputs), tokens), "\(key)=\(value)")
        }
        for (key, _) in metadata {
            XCTAssertFalse(try accepts(onnx(metadata.filter { $0.0 != key }, inputs: inputs), tokens), "no \(key)")
        }
        XCTAssertFalse(try accepts(onnx(metadata, inputs: [("x", 7)]), tokens))
        XCTAssertFalse(try accepts(onnx(metadata, inputs: inputs + [("other", 7)]), tokens))
        XCTAssertFalse(try accepts(onnx(metadata, inputs: inputs, sounds: 10), tokens), "a sound past the table's end")
        XCTAssertFalse(try accepts(Data("not a model".utf8), tokens))
        XCTAssertFalse(try accepts(Data(), tokens))
        XCTAssertFalse(try accepts(onnx(metadata, inputs: inputs), "a 1\n"))
        // Cut off anywhere: refused or accepted, never a crash.
        let whole = onnx(metadata, inputs: inputs)
        for n in 0..<whole.count { _ = ONNXSummary.parse(whole.prefix(n)) }
    }

    /// Lines that make sherpa-onnx quit the app are dropped, and the clean list is saved.
    func testSoundListIsTidied() throws {
        XCTAssertTrue(try accepts(onnx(metadata, inputs: inputs), tokens + "a 9\nx y 5\n\nabc 7\nb -1\r\n"))
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("tokens.txt"), encoding: .utf8), tokens)
    }

    func testImpossiblePiperSettingsAreRefused() {
        func config(_ rate: String, _ speakers: String) -> Data {
            Data("{\"audio\":{\"sample_rate\":\(rate)},\"num_speakers\":\(speakers),\"phoneme_id_map\":{\"a\":[1]}}".utf8)
        }
        XCTAssertNoThrow(try PiperConfig(json: config("22050", "904")))
        for (rate, speakers) in [("0", "1"), ("-5", "1"), ("22050", "2000000000"), ("22050", "-3")] {
            XCTAssertThrowsError(try PiperConfig(json: config(rate, speakers)))
        }
    }

    // MARK: Links

    func testEncodedFolderNames() {
        XCTAssertEqual(HFLocation.parse("https://huggingface.co/a/b/tree/main/en%20US/amy")?.folder, "en US/amy")
        XCTAssertNil(HFLocation.parse("https://huggingface.co/a/b/tree/main/%2E%2E/x"))
        XCTAssertNil(HFLocation.parse("https://huggingface.co/a/b/tree/main/x%2Fy"))
    }
}
