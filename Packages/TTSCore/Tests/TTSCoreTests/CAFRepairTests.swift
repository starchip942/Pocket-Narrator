import XCTest
@testable import TTSCore

final class CAFRepairTests: XCTestCase {
    /// 16-bit mono at 48 kHz, as Apple's own file writer makes it, with the length of the audio given by `length`.
    private func file(frames: Int, length: Int64, spare: Int = 0) throws -> URL {
        func big<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.bigEndian) { Data($0) } }
        var d = Data("caff".utf8) + big(UInt16(1)) + big(UInt16(0))
        d += Data("desc".utf8) + big(Int64(32)) + big(48_000.0.bitPattern) + Data("lpcm".utf8)
        d += big(UInt32(2)) + big(UInt32(2)) + big(UInt32(1)) + big(UInt32(1)) + big(UInt32(16))
        d += Data("free".utf8) + big(Int64(100)) + Data(count: 100)
        d += Data("data".utf8) + big(length) + big(UInt32(0)) + Data(count: frames * 2 + spare)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        try d.write(to: url)
        return url
    }

    func testFillsInTheLength() throws {
        for unknown in [Int64(-1), 0, 4] {
            let url = try file(frames: 96_000, length: unknown, spare: 1)
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertEqual(CAFRepair.close(url), 2)
            let data = try Data(contentsOf: url)
            let at = try XCTUnwrap(data.range(of: Data("data".utf8))).upperBound
            XCTAssertEqual(data[at..<at + 8].reduce(Int64(0)) { $0 << 8 | Int64($1) }, 4 + 192_000)
            XCTAssertEqual(CAFRepair.close(url), 2) // again changes nothing
        }
    }

    func testKeepsAGoodLengthAndRefusesOtherFiles() throws {
        let url = try file(frames: 96_000, length: 4 + 48_000 * 2)
        defer { try? FileManager.default.removeItem(at: url) }
        let before = try Data(contentsOf: url)
        XCTAssertEqual(CAFRepair.close(url), 1)
        XCTAssertEqual(try Data(contentsOf: url), before)
        try Data("hello, not audio".utf8).write(to: url)
        XCTAssertNil(CAFRepair.close(url))
        try Data().write(to: url)
        XCTAssertNil(CAFRepair.close(url))
    }
}
