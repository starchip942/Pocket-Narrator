import Foundation

/// Caramel 2's voices and tones. The model has two speakers; each can read in six ways.
public enum CaramelVoice {
    public enum Speaker: String, CaseIterable, Sendable {
        case female, male
        /// The speaker's name in the model's voices file.
        public var key: String { "caramel-2-\(rawValue)" }
    }

    public enum Tone: String, CaseIterable, Sendable {
        case normal, happy, excited, thinking, serious, shout

        /// Shorter than the original's wording: measured, that gave fewer bad takes and more natural speech.
        public var instruction: String {
            switch self {
            case .normal: return ""
            case .thinking: return "calm and thoughtful, speaking clearly"
            case .happy: return "happy, speaking clearly"
            case .excited: return "excited, speaking clearly"
            case .serious: return "serious, speaking clearly"
            case .shout: return "loud and energetic, speaking clearly"
            }
        }
    }

    public static func id(_ speaker: Speaker, _ tone: Tone) -> String {
        tone == .normal ? speaker.rawValue : "\(speaker.rawValue)-\(tone.rawValue)"
    }

    /// "male-happy" → male, happy. Unknown parts fall back to the female voice and the normal tone.
    public static func parse(_ id: String) -> (speaker: Speaker, tone: Tone) {
        let parts = id.split(separator: "-", maxSplits: 1).map(String.init)
        return (parts.first.flatMap(Speaker.init) ?? .female, parts.count > 1 ? Tone(rawValue: parts[1]) ?? .normal : .normal)
    }

    /// What the model gets: the tone in brackets, then the text. Brackets at the start are an instruction to the
    /// model, so a text that begins with some of its own loses them, or those words would never be read.
    public static func prompt(_ text: String, tone: Tone) -> String {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("(") || text.hasPrefix("（") {
            text.removeFirst()
            if let close = text.firstIndex(where: { $0 == ")" || $0 == "）" }) {
                let rest = text[text.index(after: close)...]
                let joiner = rest.first.map { $0.isPunctuation } == true || rest.isEmpty ? "" : ","
                text = text[..<close] + joiner + rest
            }
        }
        // Without a mark at the end the model may go on talking.
        if let last = text.last(where: { !"\"”’')".contains($0) }), last.isLetter || last.isNumber { text += "." }
        return tone.instruction.isEmpty ? text : "(\(tone.instruction))\(text)"
    }

    /// People speak at 12 to 20 characters a second. A version far outside that got stuck or skipped words. Very short
    /// texts vary too much to tell.
    public static func isNormalPace(_ text: String, seconds: Double) -> Bool {
        guard text.count >= 30, seconds > 0 else { return true }
        return (9...26).contains(Double(text.count) / seconds)
    }

    /// The most 160 ms steps a text can sensibly take (under 7 characters a second), so a stuck version ends soon.
    public static func mostSteps(for text: String) -> Int { Int((Double(text.count) / 7 + 3) / 0.16) }
}

/// The byte-pair tokenizer Caramel 2 uses (tokenizer.json: "▁" for spaces, bytes for unknown characters).
public final class CaramelTokenizer: @unchecked Sendable {
    public static let start = 1, audioStart = 101

    private struct Pair: Hashable { let a, b: Int }
    private let vocab: [String: Int]
    /// Pair of tokens → its rank (lower merges first) and what it becomes.
    private var merges: [Pair: (rank: Int, id: Int)] = [:]
    private var bytes = [Int](repeating: 0, count: 256)

    public enum Problem: Error { case badFile }

    public init(json: Data) throws {
        struct File: Decodable {
            struct Model: Decodable { let vocab: [String: Int]; let merges: [String] }
            let model: Model
        }
        guard let file = try? JSONDecoder().decode(File.self, from: json) else { throw Problem.badFile }
        // Compared scalar by scalar: Swift's == would treat "é" and "e"+accent as one entry.
        vocab = file.model.vocab
        merges.reserveCapacity(file.model.merges.count)
        for (rank, merge) in file.model.merges.enumerated() {
            guard let space = merge.unicodeScalars.firstIndex(of: " ") else { continue }
            let a = String(merge.unicodeScalars[..<space]), b = String(merge.unicodeScalars[merge.unicodeScalars.index(after: space)...])
            guard let ia = vocab[a], let ib = vocab[b], let joined = vocab[a + b] else { continue }
            let pair = Pair(a: ia, b: ib)
            if merges[pair] == nil { merges[pair] = (rank, joined) }
        }
        for value in 0..<256 {
            guard let id = vocab[String(format: "<0x%02X>", value)] else { throw Problem.badFile }
            bytes[value] = id
        }
    }

    /// Token numbers for `text`, with the start mark.
    public func encode(_ text: String) -> [Int] {
        let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !clean.isEmpty else { return [Self.start] }
        var tokens: [Int] = []
        for scalar in ("▁" + clean.replacingOccurrences(of: " ", with: "▁")).unicodeScalars {
            if let id = vocab[String(scalar)] {
                tokens.append(id)
            } else {
                tokens += String(scalar).utf8.map { bytes[Int($0)] }
            }
        }
        // Join the best-ranked neighbours until none are left. Parts are a few hundred characters, so a simple scan does.
        while tokens.count > 1 {
            var best: (rank: Int, at: Int, id: Int)?
            for i in 0..<(tokens.count - 1) {
                if let m = merges[Pair(a: tokens[i], b: tokens[i + 1])], best == nil || m.rank < best!.rank { best = (m.rank, i, m.id) }
            }
            guard let best else { break }
            tokens[best.at] = best.id
            tokens.remove(at: best.at + 1)
        }
        return [Self.start] + tokens
    }
}

/// Evens out a voice's sound and loudness: cuts rumble, adds a little presence, brings it to one loudness
/// (-16 LUFS, what podcasts use) and holds the peaks. Caramel 2's raw parts differ in level, and VoxCPM2 is 10 to 20 dB
/// quieter than the other models, with sharp s sounds. Kokoro's 54 voices were up to 13 dB apart, and well below both.
public enum VoiceMastering {
    struct Biquad {
        var b0, b1, b2, a1, a2: Double

        func run(_ x: [Double]) -> [Double] {
            var y = [Double](repeating: 0, count: x.count)
            var z1 = 0.0, z2 = 0.0
            for i in x.indices {
                let v = b0 * x[i] + z1
                z1 = b1 * x[i] - a1 * v + z2
                z2 = b2 * x[i] - a2 * v
                y[i] = v
            }
            return y
        }

        static func highPass(_ frequency: Double, rate: Double) -> Biquad {
            let w = 2 * Double.pi * frequency / rate, alpha = sin(w) / 2.0.squareRoot(), c = cos(w), a0 = 1 + alpha
            return Biquad(b0: (1 + c) / 2 / a0, b1: -(1 + c) / a0, b2: (1 + c) / 2 / a0, a1: -2 * c / a0, a2: (1 - alpha) / a0)
        }

        static func lowPass(_ frequency: Double, rate: Double) -> Biquad {
            let w = 2 * Double.pi * frequency / rate, alpha = sin(w) / 2.0.squareRoot(), c = cos(w), a0 = 1 + alpha
            return Biquad(b0: (1 - c) / 2 / a0, b1: (1 - c) / a0, b2: (1 - c) / 2 / a0, a1: -2 * c / a0, a2: (1 - alpha) / a0)
        }

        /// Turns everything above `frequency` up or down.
        static func highShelf(_ frequency: Double, gain dB: Double, rate: Double) -> Biquad {
            let w = 2 * Double.pi * frequency / rate, a = pow(10, dB / 40), c = cos(w), s = 2 * a.squareRoot() * sin(w) / 2.0.squareRoot()
            let a0 = (a + 1) - (a - 1) * c + s
            return Biquad(b0: a * ((a + 1) + (a - 1) * c + s) / a0, b1: -2 * a * ((a - 1) + (a + 1) * c) / a0,
                          b2: a * ((a + 1) + (a - 1) * c - s) / a0, a1: 2 * ((a - 1) - (a + 1) * c) / a0, a2: ((a + 1) - (a - 1) * c - s) / a0)
        }

        static func peak(_ frequency: Double, gain dB: Double, q: Double, rate: Double) -> Biquad {
            let w = 2 * Double.pi * frequency / rate, alpha = sin(w) / (2 * q), a = pow(10, dB / 40), c = cos(w), a0 = 1 + alpha / a
            return Biquad(b0: (1 + alpha * a) / a0, b1: -2 * c / a0, b2: (1 - alpha * a) / a0, a1: -2 * c / a0, a2: (1 - alpha / a) / a0)
        }
    }

    /// How loud each frequency seems to an ear (BS.1770's two filters, worked out for any sample rate).
    private static func weighted(_ x: [Double], rate: Double) -> [Double] {
        let k = tan(Double.pi * 1_681.974450955533 / rate), q = 0.7071752369554196
        let top = pow(10, 3.999843853973347 / 20), middle = pow(top, 0.4996667741545416), a0 = 1 + k / q + k * k
        let shelf = Biquad(b0: (top + middle * k / q + k * k) / a0, b1: 2 * (k * k - top) / a0,
                           b2: (top - middle * k / q + k * k) / a0, a1: 2 * (k * k - 1) / a0, a2: (1 - k / q + k * k) / a0)
        let h = tan(Double.pi * 38.13547087602444 / rate), p = 0.5003270373238773, c0 = 1 + h / p + h * h
        let high = Biquad(b0: 1, b1: -2, b2: 1, a1: 2 * (h * h - 1) / c0, a2: (1 - h / p + h * h) / c0)
        return high.run(shelf.run(x))
    }

    /// Integrated loudness (ITU-R BS.1770) of mono audio, or nil when it's silent.
    static func loudness(_ x: [Double], sampleRate: Int = 48_000) -> Double? {
        let k = weighted(x, rate: Double(sampleRate)), block = sampleRate * 2 / 5, hop = sampleRate / 10
        var powers: [Double] = []
        var start = 0
        repeat {
            let end = min(start + block, k.count)
            var sum = 0.0
            for i in start..<end { sum += k[i] * k[i] }
            powers.append(sum / Double(block))
            start += hop
        } while start + block <= k.count
        func level(_ p: Double) -> Double { -0.691 + 10 * log10(max(p, 1e-20)) }
        func mean(_ p: [Double]) -> Double { p.reduce(0, +) / Double(p.count) }
        let audible = powers.filter { level($0) > -70 }
        guard !audible.isEmpty else { return nil }
        let gate = level(mean(audible)) - 10
        let kept = audible.filter { level($0) > gate }
        return kept.isEmpty ? nil : level(mean(kept))
    }

    /// Only the frequencies between `low` and `high` (48 kHz).
    public static func band(_ x: [Double], from low: Double, to high: Double) -> [Double] {
        Biquad.lowPass(high, rate: 48_000).run(Biquad.highPass(low, rate: 48_000).run(x))
    }

    /// Mono in, the same length out. `treble`: decibels added above 3.5 kHz.
    public static func master(_ samples: [Float], sampleRate: Int = 48_000, target: Double = -16, treble: Double = 0) -> [Float] {
        guard samples.contains(where: { abs($0) > 0.001 }) else { return samples }
        let rate = Double(sampleRate)
        var y = Biquad.peak(2_700, gain: 1, q: 0.8, rate: rate).run(Biquad.highPass(72, rate: rate).run(samples.map(Double.init)))
        if treble != 0 { y = Biquad.highShelf(3_500, gain: treble, rate: rate).run(y) }
        guard let before = loudness(y, sampleRate: sampleRate), before > -55 else { return y.map(Float.init) }
        // Some VoxCPM2 voices (Walter, Arthur) come out so quiet that 24 dB wasn't enough.
        let most = 34.0
        let ceiling = pow(10, -1.35 / 20), ms = max(1, sampleRate / 1_000)
        let peaks = stride(from: 0, to: y.count, by: ms).map { s in y[s..<min(s + ms, y.count)].reduce(0) { max($0, abs($1)) } }
        var gain = min(most, target - before)
        var out = y
        for _ in 0..<3 {
            let factor = pow(10, gain / 20)
            // How far each millisecond is over the ceiling; eased in 12 ms ahead and held for 32 ms, so it isn't heard.
            let over = peaks.map { min(0, 20 * log10(ceiling / max($0 * factor, 1e-9))) }
            if let worst = over.min(), worst < 0 {
                let held = over.indices.map { i in over[max(0, i - 32)...min(over.count - 1, i + 12)].min()! }
                let kernel = (-10...10).map { exp(-Double($0 * $0) / 32) }, total = kernel.reduce(0, +)
                let smooth = held.indices.map { i in
                    zip(-10...10, kernel).reduce(0) { $0 + held[min(max(i + $1.0, 0), held.count - 1)] * $1.1 } / total
                }
                for i in y.indices {
                    let p = Double(i) / Double(ms), j = min(Int(p), smooth.count - 1), next = min(j + 1, smooth.count - 1)
                    out[i] = y[i] * pow(10, (gain + smooth[j] + (smooth[next] - smooth[j]) * (p - Double(j))) / 20)
                }
            } else {
                for i in y.indices { out[i] = y[i] * factor }
            }
            guard let after = loudness(out, sampleRate: sampleRate), gain < most, target - after >= 0.06 else { break }
            gain = min(most, gain + target - after)
        }
        let peak = out.reduce(0) { max($0, abs($1)) }
        let last = peak > ceiling ? ceiling / peak : 1
        return out.map { Float($0 * last) }
    }
}
