import XCTest
@testable import TTSCore

final class CAFWriterTests: XCTestCase {
    private func temporaryFile() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf") }

    func testFinishedFile() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try CAFWriter(url: url, sampleRate: 24_000)
        try writer.append([0, 1, -1, 2, .nan])
        try writer.append([0.5])
        try writer.close()
        try writer.close()
        XCTAssertEqual(writer.framesWritten, 6)
        let data = try Data(contentsOf: url)
        let parts: [[UInt8]] = [
            Array("caff".utf8), [0, 1, 0, 0],
            Array("desc".utf8), [0, 0, 0, 0, 0, 0, 0, 32], [0x40, 0xD7, 0x70, 0, 0, 0, 0, 0], Array("lpcm".utf8),
            [0, 0, 0, 2, 0, 0, 0, 2, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 16],
            Array("data".utf8), [0, 0, 0, 0, 0, 0, 0, 16, 0, 0, 0, 0],
            [0, 0, 0xFF, 0x7F, 0x01, 0x80, 0xFF, 0x7F, 0, 0, 0x00, 0x40],
        ]
        XCTAssertEqual([UInt8](data), Array(parts.joined()))
    }

    /// The app closed mid-reading: what was written is on disk before the file is closed, and can be recovered.
    func testUnfinishedFileIsRecovered() throws {
        let url = temporaryFile(), copy = temporaryFile()
        defer { for file in [url, copy] { try? FileManager.default.removeItem(at: file) } }
        let writer = try CAFWriter(url: url, sampleRate: 24_000)
        try writer.append([Float](repeating: 0.1, count: 48_000))
        try FileManager.default.copyItem(at: url, to: copy)
        XCTAssertEqual(CAFRepair.close(copy), 2)
        try writer.close()
        XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: url))
    }
}
