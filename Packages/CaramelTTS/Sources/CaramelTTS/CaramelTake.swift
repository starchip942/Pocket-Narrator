import Foundation
import MLX
import TTSCore

/// One version of a part, and how to tell which version is the cleanest (after the original's own scoring: a clear
/// single voice, quiet pauses, the right timbre, a normal pace and a proper ending).
struct CaramelTake {
    let latents: [Float] // frames × 64
    let audio: [Float]
    let stopped: Bool

    static func best(of takes: [CaramelTake], timbre: [Float]) throws -> CaramelTake? {
        guard takes.count > 1 else { return takes.first }
        let lengths = (takes.contains(where: \.stopped) ? takes.filter(\.stopped) : takes).map { Double($0.audio.count) }.sorted()
        let usual = (lengths[(lengths.count - 1) / 2] + lengths[lengths.count / 2]) / 2 / 48_000
        let reference = unit(timbre)
        return try takes.map { ($0, try $0.score(usual: usual, reference: reference)) }.max { $0.1 < $1.1 }?.0
    }

    private func score(usual: Double, reference: [Float]) throws -> Double {
        let window = 1_440, hop = 480
        guard audio.count > window * 4 else { return -100 }
        let x = audio.map(Double.init)
        let voice = Self.band(x, 80), middle = Self.band(x, 150)

        // How clearly pitched the voiced moments are, and how much is creaky (below 79 Hz).
        let levels = Self.levels(voice, window, hop), loud = Self.percentile(levels, 0.9)
        let voiced = levels.indices.filter { levels[$0] > max(0.012, 0.25 * loud) }
        var clarity = 0.0, creak = 1.0
        if voiced.count >= 4 {
            var frames: [Float] = []
            frames.reserveCapacity(voiced.count * window)
            for f in voiced {
                let part = voice[(f * hop)..<(f * hop + window)], mean = part.reduce(0, +) / Double(window)
                frames += part.map { Float($0 - mean) }
            }
            let (peaks, at) = try withError { errors in
                let spectrum = abs(MLXFFT.rfft(MLXArray(frames, [voiced.count, window]), n: 4_096, axis: 1))
                let correlation = MLXFFT.irfft(spectrum * spectrum, n: 4_096, axis: 1)
                let lags = correlation[0..., 120..<738] / (correlation[0..., ..<1] + 1e-8)
                let peaks = lags.max(axis: 1), at = argMax(lags, axis: 1).asType(.int32)
                eval(peaks, at)
                try errors.check()
                return (peaks.asArray(Float.self).map(Double.init), at.asArray(Int32.self))
            }
            clarity = Self.percentile(peaks, 0.5)
            creak = Double(at.filter { $0 + 120 > 607 }.count) / Double(at.count)
        }
        // Sound left in the pauses.
        let all = Self.levels(middle, window, hop), inner = all.count > 40 ? Array(all[15..<(all.count - 15)]) : all
        let limit = Self.percentile(inner, 0.35), quiet = inner.filter { $0 <= limit }
        let murmur = max(0, (quiet.isEmpty ? 0 : Self.percentile(quiet, 0.75)) / (Self.percentile(inner, 0.9) + 1e-8) - 0.03)
        // Timbre: the average of the louder feature frames against the voice's own.
        let frames = stride(from: 0, to: latents.count - 63, by: 64).map { Array(latents[$0..<($0 + 64)]) }
        let sizes = frames.map { Double($0.reduce(0) { $0 + $1 * $1 }).squareRoot() }, floor = frames.count > 4 ? Self.percentile(sizes, 0.25) : 0
        var mean = [Float](repeating: 0, count: 64)
        for (f, size) in zip(frames, sizes) where size >= floor { for i in 0..<64 { mean[i] += f[i] } }
        let likeness = Double(zip(Self.unit(mean), reference).reduce(0) { $0 + $1.0 * $1.1 })
        let pace = abs(Double(audio.count) / 48_000 - usual) / max(usual, 1)
        return 2.6 * clarity - 2.2 * creak - 3.5 * murmur + 1.6 * likeness - 2.2 * pace - (stopped ? 0 : 3.5)
    }

    private static func unit(_ v: [Float]) -> [Float] {
        let size = v.reduce(0) { $0 + $1 * $1 }.squareRoot() + 1e-8
        return v.map { $0 / size }
    }

    private static func band(_ x: [Double], _ low: Double) -> [Double] { VoiceMastering.band(x, from: low, to: 3_400) }

    private static func levels(_ x: [Double], _ window: Int, _ hop: Int) -> [Double] {
        (0...((x.count - window) / hop)).map { f in
            var sum = 0.0
            for i in (f * hop)..<(f * hop + window) { sum += x[i] * x[i] }
            return (sum / Double(window)).squareRoot()
        }
    }

    private static func percentile(_ x: [Double], _ p: Double) -> Double {
        guard !x.isEmpty else { return 0 }
        let s = x.sorted(), at = p * Double(s.count - 1), i = Int(at)
        return s[i] + (s[min(i + 1, s.count - 1)] - s[i]) * (at - Double(i))
    }
}
