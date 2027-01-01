import Foundation

/// Writes one-channel, 16-bit audio to a Core Audio file (.caf). Every part is handed to the system as it's made,
/// so it's still there if iOS closes the app in the middle of a reading (`CAFRepair` then fills in the length).
public final class CAFWriter {
    public private(set) var framesWritten = 0
    private let file: FileHandle
    private var isClosed = false

    private static let lengthOffset: UInt64 = 56 // after the header (8), the format (12 + 32) and "data" (4)

    public init(url: URL, sampleRate: Int) throws {
        func bytes<T: FixedWidthInteger>(_ n: T) -> [UInt8] { withUnsafeBytes(of: n.bigEndian) { Array($0) } }
        var header = Data("caff".utf8)
        header += bytes(UInt16(1)) + bytes(UInt16(0)) // version, flags
        header += Data("desc".utf8) + bytes(Int64(32)) + bytes(Double(sampleRate).bitPattern) + Data("lpcm".utf8)
        // Little-endian integers; 2 bytes a packet, 1 frame a packet, 1 channel, 16 bits.
        for n: UInt32 in [2, 2, 1, 1, 16] { header += bytes(n) }
        // A length of -1 means "until the end of the file"; then the edit count.
        header += Data("data".utf8) + bytes(Int64(-1)) + bytes(UInt32(0))
        try header.write(to: url)
        file = try FileHandle(forWritingTo: url)
        try file.seekToEnd()
    }

    deinit { try? close() }

    public func append(_ samples: [Float]) throws {
        let audio = samples.map { sample -> Int16 in
            guard sample.isFinite else { return 0 }
            return Int16((min(max(sample, -1), 1) * 32767).rounded()).littleEndian
        }
        try file.write(contentsOf: audio.withUnsafeBytes { Data($0) })
        framesWritten += samples.count
    }

    /// Fills in the length. Call before the file is played or shared.
    public func close() throws {
        guard !isClosed else { return }
        isClosed = true
        defer { try? file.close() }
        try file.seek(toOffset: Self.lengthOffset)
        try file.write(contentsOf: withUnsafeBytes(of: Int64(4 + framesWritten * 2).bigEndian) { Data($0) })
    }
}
