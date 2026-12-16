import XCTest
@testable import TTSCore

final class AudioMathTests: XCTestCase {
    func testLoudChunkIsScaledToTarget() {
        let out = AudioMath.peakNormalized([0.1, -1.2, 0.5])
        XCTAssertEqual(out.map { abs($0) }.max()!, 0.9, accuracy: 1e-6)
        XCTAssertEqual(out[0] / out[2], 0.1 / 0.5, accuracy: 1e-6) // shape kept
    }

    func testQuietChunkIsUntouched() {
        let input: [Float] = [0.2, -0.5, 0.94]
        XCTAssertEqual(AudioMath.peakNormalized(input), input)
        XCTAssertEqual(AudioMath.peakNormalized([]), [])
    }

    func testPauseLengths() {
        XCTAssertEqual(AudioMath.pause(sampleRate: 24_000, endsParagraph: false).count, 2_880)
        XCTAssertEqual(AudioMath.pause(sampleRate: 24_000, endsParagraph: true).count, 10_800)
    }

    func testEdgeFadesStartAndEndAtZero() {
        let out = AudioMath.withEdgeFades([Float](repeating: 1, count: 1_000), sampleRate: 24_000)
        XCTAssertEqual(out.first!, 0)
        XCTAssertEqual(out.last!, 0)
        XCTAssertEqual(out[500], 1)
    }

    func testFriendlyEstimates() {
        XCTAssertEqual(SpeedEstimator.friendly(seconds: 0.2), "About 1 sec")
        XCTAssertEqual(SpeedEstimator.friendly(seconds: 42), "About 42 sec")
        XCTAssertEqual(SpeedEstimator.friendly(seconds: 12 * 60), "About 12 min")
        XCTAssertEqual(SpeedEstimator.friendly(seconds: 80 * 60), "About 1 h 20 min")
        XCTAssertEqual(SpeedEstimator.friendly(seconds: 120 * 60), "About 2 h")
        XCTAssertEqual(SpeedEstimator(charactersPerSecond: 50).secondsToGenerate(characterCount: 500), 10)
    }
}
