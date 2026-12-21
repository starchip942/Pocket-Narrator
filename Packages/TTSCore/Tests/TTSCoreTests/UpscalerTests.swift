import XCTest
@testable import TTSCore

final class UpscalerTests: XCTestCase {
    func testHalfPrecisionNumbers() {
        XCTAssertEqual(HalfPrecisionFile.float(0x3C00), 1)
        XCTAssertEqual(HalfPrecisionFile.float(0xC000), -2)
        XCTAssertEqual(HalfPrecisionFile.float(0x3555), 0.33325195)
        XCTAssertEqual(HalfPrecisionFile.float(0x0001), 5.9604645e-8)
        XCTAssertEqual(HalfPrecisionFile.float(0x8000), 0)
        XCTAssertEqual(HalfPrecisionFile.float(0x7C00), .infinity)
    }

    func testFourierTransformFindsATone() {
        let size = 64
        var re = (0..<size).map { Float(cos(2 * Double.pi * 5 * Double($0) / Double(size))) }, im = [Float](repeating: 0, count: size)
        FourierTransform(size: size).run(&re, &im)
        for k in 0..<size { XCTAssertEqual(re[k], k == 5 || k == size - 5 ? 32 : 0, accuracy: 1e-3); XCTAssertEqual(im[k], 0, accuracy: 1e-3) }
    }

    func testDamagedFilesAreRefused() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        for data in [Data(), Data("hello, this is not a model".utf8), Data([2, 0, 0, 0, 0, 0, 0, 0]) + Data("{}".utf8)] {
            try data.write(to: url)
            XCTAssertThrowsError(try VoiceUpscaler(file: url))
        }
        XCTAssertThrowsError(try VoiceUpscaler(file: url.appendingPathExtension("gone")))
    }

    /// With the real weights (LAVASR_FILE, set in CI): sound above 12 kHz while the voice speaks, silence in a pause.
    func testRealWeights() throws {
        guard let path = ProcessInfo.processInfo.environment["LAVASR_FILE"] else { throw XCTSkip("LAVASR_FILE isn't set") }
        let upscaler = try VoiceUpscaler(file: URL(fileURLWithPath: path))
        // A buzz like a voice (140 Hz and its overtones) for 0.3 s, then a pause.
        var voice = (0..<7_200).map { i -> Float in
            (1...70).reduce(Float(0)) { $0 + sin(Float(i) * Float($1) * 140 * 2 * .pi / 24_000) / Float($1) } * 0.3
        }
        voice += [Float](repeating: 0, count: 7_200)
        let out = upscaler.process(voice)
        func highs(_ from: Int) -> Float {
            var re = (0..<2_048).map { n in out[from + n] * Float(0.5 - 0.5 * cos(2 * Double.pi * Double(n) / 2_048)) }
            var im = [Float](repeating: 0, count: 2_048)
            FourierTransform(size: 2_048).run(&re, &im)
            return (540..<700).reduce(0) { $0 + re[$1] * re[$1] + im[$1] * im[$1] } // 12.7 to 16.4 kHz
        }
        XCTAssertGreaterThan(highs(6_000), 1e-3)
        XCTAssertLessThan(highs(22_000), highs(6_000) / 10_000)
        XCTAssertLessThan(out[22_000..<28_800].map(abs).max()!, 1e-3)
    }

    /// Whatever the network says, the voice itself must come through untouched. Weights of zero are enough to check that.
    func testTheVoiceItselfStaysTheSame() throws {
        var shapes: [String: [Int]] = [
            "mel": [1025, 80], "backbone.embed.weight": [512, 80, 7], "backbone.embed.bias": [512], "backbone.norm.weight": [512],
            "backbone.norm.bias": [512], "backbone.final_layer_norm.weight": [512], "backbone.final_layer_norm.bias": [512],
            "head.out.weight": [2050, 512], "head.out.bias": [2050],
        ]
        for n in 0..<8 {
            let p = "backbone.convnext.\(n)."
            shapes[p + "dwconv.weight"] = [512, 1, 7]; shapes[p + "pwconv1.weight"] = [1536, 512]; shapes[p + "pwconv1.bias"] = [1536]
            shapes[p + "pwconv2.weight"] = [512, 1536]
            for name in ["dwconv.bias", "norm.weight", "norm.bias", "pwconv2.bias", "gamma"] { shapes[p + name] = [512] }
        }
        var header: [String: Any] = [:], size = 0
        for (name, shape) in shapes {
            let bytes = shape.reduce(2, *)
            header[name] = ["dtype": "F16", "shape": shape, "data_offsets": [size, size + bytes]]
            size += bytes
        }
        let json = try JSONSerialization.data(withJSONObject: header)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try (withUnsafeBytes(of: UInt64(json.count).littleEndian) { Data($0) } + json + Data(count: size)).write(to: url)
        let upscaler = try VoiceUpscaler(file: url)

        let voice = (0..<1_000).map { 0.5 * sin(Float($0) * 0.3) * sin(Float($0) * .pi / 1_000) }
        let out = upscaler.process(voice)
        XCTAssertEqual(out.count, 2_000)
        for i in voice.indices { XCTAssertEqual(out[2 * i], voice[i], accuracy: 0.003) }
        XCTAssertEqual(upscaler.process([]).count, 0)
        XCTAssertEqual(upscaler.process([Float](repeating: 0, count: 10)), [Float](repeating: 0, count: 20))
        XCTAssertEqual(upscaler.process([0.1, 0.2, 0.1]).count, 6)
    }
}
