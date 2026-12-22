import Foundation

/// The sentence a newly imported voice reads before it's added, and how to tell speech from noise.
public enum VoiceTrial {
    public static let sentence = "The quick brown fox jumps over the lazy dog. She sells fresh bread every morning."

    /// Speech rises and falls with every syllable and pause. Noise and hum stay equally loud all the way through.
    /// Measured on the test voices (docs/IMPORTING.md): real ones vary by 0.6 or more, a broken one by under 0.1.
    public static func soundsLikeSpeech(_ samples: [Float], sampleRate: Int) -> Bool {
        guard sampleRate > 0, samples.count > sampleRate, samples.allSatisfy(\.isFinite) else { return false }
        let frame = max(1, sampleRate / 43) // about 23 ms
        let loudness = stride(from: 0, to: samples.count - frame + 1, by: frame).map { start -> Float in
            (samples[start..<start + frame].reduce(0) { $0 + $1 * $1 } / Float(frame)).squareRoot()
        }
        let mean = loudness.reduce(0, +) / Float(loudness.count)
        guard mean > 0.0005 else { return false } // silence
        let spread = (loudness.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(loudness.count)).squareRoot()
        return spread / mean > 0.3
    }
}
