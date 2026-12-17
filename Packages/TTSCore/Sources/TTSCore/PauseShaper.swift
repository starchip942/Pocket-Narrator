import Foundation

/// Kokoro reads a whole sentence best in one pass: short pieces come out muffled. But inside one pass it only
/// leaves ~0.1 s at a comma or full stop. This finds those short gaps in the finished audio and lengthens them to
/// natural pauses, and makes words written in capitals a little louder, without cutting the reading into pieces.
public enum PauseShaper {
    /// Total pause wanted at each mark, in seconds at normal speed.
    public static let targets: [Character: Double] = [
        ",": 0.24, ";": 0.32, ":": 0.32, "—": 0.30, ".": 0.48, "!": 0.48, "?": 0.48, "…": 0.55,
    ]

    public struct Gap: Equatable {
        public var start: Int
        public var end: Int
        public var length: Int { end - start }
    }

    /// Quiet stretches of at least `minimum` seconds, not counting the silence at the very start and end.
    public static func gaps(in samples: [Float], sampleRate: Int, minimum: Double = 0.05) -> [Gap] {
        let frame = max(1, sampleRate / 100) // 10 ms
        let frames = samples.count / frame
        guard frames > 2 else { return [] }
        var rms = [Float](repeating: 0, count: frames)
        for f in 0..<frames {
            var sum: Float = 0
            for i in (f * frame)..<((f + 1) * frame) { sum += samples[i] * samples[i] }
            rms[f] = (sum / Float(frame)).squareRoot()
        }
        let loud = rms.max() ?? 0
        let threshold = max(0.004, loud * 0.06)
        guard let first = rms.firstIndex(where: { $0 > threshold }),
              let last = rms.lastIndex(where: { $0 > threshold }) else { return [] }
        let minFrames = Int((minimum * 100).rounded(.up))
        var out: [Gap] = []
        var runStart: Int?
        for f in first...last {
            if rms[f] <= threshold {
                if runStart == nil { runStart = f }
            } else if let s = runStart {
                if f - s >= minFrames { out.append(Gap(start: s * frame, end: f * frame)) }
                runStart = nil
            }
        }
        return out
    }

    /// Positions (as fractions of the sounds string) and targets of the pause marks inside a pass. A mark at the
    /// very end isn't included: the pause after a pass is added by the caller.
    static func marks(in sounds: [Character]) -> [(position: Double, target: Double)] {
        var out: [(Double, Double)] = []
        var lastSpoken = sounds.lastIndex { targets[$0] == nil && $0 != " " && $0 != "”" && $0 != "“" } ?? -1
        if lastSpoken < 0 { lastSpoken = sounds.count }
        var i = 0
        while i < sounds.count {
            if let t = targets[sounds[i]], i < lastSpoken {
                // "..." or "?!" count once, with the longest target.
                var j = i, best = t
                while j + 1 < sounds.count, let next = targets[sounds[j + 1]] { j += 1; best = max(best, next) }
                out.append((Double(i) / Double(max(1, sounds.count)), best))
                i = j + 1
                continue
            }
            i += 1
        }
        return out
    }

    /// The pause after the whole pass, from its last mark (0 if it ends without one).
    public static func trailingPause(for sounds: String) -> Double {
        for c in sounds.reversed() {
            if let t = targets[c] { return t }
            if c != " " && c != "”" && c != "“" && c != ")" { return 0 }
        }
        return 0
    }

    /// Lengthens the model's own short gaps at punctuation and boosts the words in `emphasized` (ranges of
    /// character offsets in `sounds`). `speed` shortens pauses when reading faster.
    public static func shape(_ samples: [Float], sampleRate: Int, sounds: String, emphasized: [Range<Int>] = [],
                             speed: Float = 1) -> [Float] {
        let chars = Array(sounds)
        let wanted = marks(in: chars)
        let found = gaps(in: samples, sampleRate: sampleRate)
        var audio = samples
        let duration = Double(samples.count)

        // Match each mark to a gap: the longest gaps are the punctuation pauses; keep them in time order.
        var matched: [(gap: Gap, target: Double, position: Double)] = []
        if !wanted.isEmpty, !found.isEmpty {
            let picked = found.sorted { $0.length > $1.length }.prefix(wanted.count).sorted { $0.start < $1.start }
            if picked.count == wanted.count {
                matched = zip(picked, wanted).map { ($0, $1.target, $1.position) }
            } else {
                // Fewer gaps than marks: give each gap the mark nearest to it in time.
                var used = Set<Int>()
                for gap in picked {
                    let at = Double(gap.start + gap.end) / 2 / duration
                    if let best = wanted.indices.filter({ !used.contains($0) })
                        .min(by: { abs(wanted[$0].position - at) < abs(wanted[$1].position - at) }) {
                        used.insert(best)
                        matched.append((gap, wanted[best].target, wanted[best].position))
                    }
                }
                matched.sort { $0.gap.start < $1.gap.start }
            }
        }

        // Louder capitals first (before samples move). Anchor the estimate between the matched gaps around it.
        if !emphasized.isEmpty {
            let anchors: [(pos: Double, sample: Double)] = [(0, 0)]
                + matched.map { ($0.position, Double($0.gap.start + $0.gap.end) / 2) }
                + [(1, duration)]
            func sampleAt(_ pos: Double) -> Double {
                var i = 0
                while i + 1 < anchors.count - 1, anchors[i + 1].pos <= pos { i += 1 }
                let a = anchors[i], b = anchors[min(i + 1, anchors.count - 1)]
                let span = max(1e-9, b.pos - a.pos)
                return a.sample + (pos - a.pos) / span * (b.sample - a.sample)
            }
            let n = Double(max(1, chars.count))
            let ramp = Double(sampleRate) * 0.04
            for range in emphasized {
                let from = sampleAt(Double(range.lowerBound) / n), to = sampleAt(Double(range.upperBound) / n)
                let lo = max(0, Int(from - ramp)), hi = min(audio.count, Int(to + ramp))
                guard lo < hi else { continue }
                for i in lo..<hi {
                    let t = Double(i)
                    let up = min(1, max(0, (t - (from - ramp)) / ramp))
                    let down = min(1, max(0, ((to + ramp) - t) / ramp))
                    let gain = Float(1 + 0.45 * min(up, down)) // up to about +3 dB
                    audio[i] = softLimit(audio[i] * gain)
                }
            }
        }

        // Then the pauses: add silence in the middle of each matched gap, last one first.
        let scale = 1 / Double(max(0.5, speed))
        for m in matched.reversed() {
            let extra = Int(m.target * scale * Double(sampleRate)) - m.gap.length
            guard extra > 0 else { continue }
            let mid = (m.gap.start + m.gap.end) / 2
            audio.insert(contentsOf: [Float](repeating: 0, count: extra), at: mid)
        }
        return audio
    }

    /// Straight up to 0.8, then bends smoothly toward 1.0 instead of clipping.
    static func softLimit(_ x: Float) -> Float {
        let m = abs(x)
        if m <= 0.8 { return x }
        return (x < 0 ? -1 : 1) * (0.8 + 0.2 * Float(tanh(Double((m - 0.8) / 0.2))))
    }
}
