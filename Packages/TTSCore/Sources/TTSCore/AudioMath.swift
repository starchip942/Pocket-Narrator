/// Small audio helpers used between the model and the speaker (spec §5–6).
public enum AudioMath {
    /// If any sample is louder than `threshold`, scale the chunk down so its peak is `target`.
    /// Fixes the clipping heard on Kokoro's Adam voice in testing.
    public static func peakNormalized(_ samples: [Float], threshold: Float = 0.95, target: Float = 0.9) -> [Float] {
        var peak: Float = 0
        for s in samples { peak = max(peak, abs(s)) }
        guard peak > threshold, peak > 0 else { return samples }
        let gain = target / peak
        return samples.map { $0 * gain }
    }

    /// Silence to put between chunks: a short breath between sentences, longer between paragraphs.
    public static func pause(sampleRate: Int, endsParagraph: Bool) -> [Float] {
        let seconds = endsParagraph ? 0.45 : 0.12
        return [Float](repeating: 0, count: Int(Double(sampleRate) * seconds))
    }

    /// Fade the first and last few milliseconds so chunk joins never click.
    public static func withEdgeFades(_ samples: [Float], sampleRate: Int, milliseconds: Double = 4) -> [Float] {
        let n = min(Int(Double(sampleRate) * milliseconds / 1000), samples.count / 2)
        guard n > 0 else { return samples }
        var out = samples
        for i in 0..<n {
            let g = Float(i) / Float(n)
            out[i] *= g
            out[out.count - 1 - i] *= g
        }
        return out
    }

    public static func durationSeconds(sampleCount: Int, sampleRate: Int) -> Double {
        guard sampleRate > 0 else { return 0 }
        return Double(sampleCount) / Double(sampleRate)
    }
}

/// Estimates how long a job will take from a measured speed on this device (spec §4).
public struct SpeedEstimator: Sendable {
    /// Characters generated per second of wall-clock time, from the last benchmark or job.
    public var charactersPerSecond: Double

    public init(charactersPerSecond: Double) {
        self.charactersPerSecond = max(charactersPerSecond, 0.1)
    }

    public func secondsToGenerate(characterCount: Int) -> Double {
        Double(characterCount) / charactersPerSecond
    }

    /// "About 40 sec", "About 12 min", "About 1 h 20 min".
    public static func friendly(seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s < 60 { return "About \(max(s, 1)) sec" }
        let minutes = (s + 30) / 60
        if minutes < 60 { return "About \(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "About \(h) h" : "About \(h) h \(m) min"
    }
}
