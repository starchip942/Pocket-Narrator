import Foundation

/// Core Audio files (.caf) say how long their audio is at the front, and that's only filled in when the file is closed.
/// If iOS closes the app first, the audio is all there but players may see an empty file. This fills it in.
public enum CAFRepair {
    /// Sets the length from the size of the file. Returns the seconds of audio, or nil if it isn't such a file.
    public static func close(_ url: URL) -> Double? {
        guard let file = try? FileHandle(forUpdating: url) else { return nil }
        defer { try? file.close() }
        func number(at offset: UInt64, bytes: Int) -> UInt64? {
            guard (try? file.seek(toOffset: offset)) != nil, let data = try? file.read(upToCount: bytes), data.count == bytes else { return nil }
            return data.reduce(0) { $0 << 8 | UInt64($1) }
        }
        guard let size = try? file.seekToEnd(), number(at: 0, bytes: 4) == code("caff") else { return nil }
        var offset: UInt64 = 8, sampleRate = 0.0, frameBytes: UInt64 = 0
        while let type = number(at: offset, bytes: 4), let length = number(at: offset + 4, bytes: 8) {
            let body = offset + 12
            if type == code("desc") {
                guard let rate = number(at: body, bytes: 8), let packet = number(at: body + 16, bytes: 4),
                      number(at: body + 20, bytes: 4) == 1 else { return nil } // one frame per packet: uncompressed
                sampleRate = Double(bitPattern: rate)
                frameBytes = packet
            } else if type == code("data") {
                // Four bytes of edit count, then the audio.
                guard sampleRate > 0, frameBytes > 0, size >= body + 4 else { return nil }
                let frames = (size - body - 4) / frameBytes
                // A length that fits was filled in properly: nothing to do (other parts may follow the audio).
                if length > 4, length <= size - body { return Double((length - 4) / frameBytes) / sampleRate }
                let real = 4 + frames * frameBytes
                let bytes = (0..<8).map { UInt8(truncatingIfNeeded: real >> (56 - 8 * UInt64($0))) }
                guard (try? file.seek(toOffset: offset + 4)) != nil, (try? file.write(contentsOf: Data(bytes))) != nil else { return nil }
                return Double(frames) / sampleRate
            }
            guard length < size else { return nil }
            offset = body + length
        }
        return nil
    }

    private static func code(_ s: String) -> UInt64 { s.utf8.reduce(0) { $0 << 8 | UInt64($1) } }
}
