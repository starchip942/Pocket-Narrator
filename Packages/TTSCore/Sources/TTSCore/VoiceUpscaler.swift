import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

/// Gives Kokoro's 24 kHz speech the high sounds it lacks (above 11 kHz), as 48 kHz audio. Everything below stays
/// exactly Kokoro's own.
///
/// The network is LavaSR v2 by Yatharth Sharma (github.com/ysharma3501/LavaSR, Apache-2.0): it looks at the voice 94
/// times a second and predicts the missing part of its spectrum. This is our own version of its code, run on the CPU,
/// with two changes: the raw model adds a constant faint hiss above 17 kHz, also in silence, so the new part ends
/// at about 17.5 kHz and is never louder than the voice's own top end at that moment (docs/KOKORO-QUALITY.md).
public final class VoiceUpscaler: @unchecked Sendable {
    public static let inputRate = 24_000, outputRate = 48_000

    public enum Problem: Error { case damagedFile }

    private static let size = 2_048, hop = 512, mels = 80, width = 512, inner = 1_536, layers = 8
    /// The spectrum lines that are predicted: 10.7 to 18.5 kHz.
    private static let first = 456, last = 790

    private struct Layer { let shift, shiftBias, normScale, normBias, a, aBias, b, bBias, gamma: [Float] }

    private let melBank, embed, embedBias, normScale, normBias, finalScale, finalBias, head, headBias: [Float]
    private let blocks: [Layer]
    private let window: [Float]
    private let fft = FourierTransform(size: VoiceUpscaler.size)
    /// Crossover per predicted line: how much of the new sound goes in, and how much of the original stays.
    private let fadeIn, fadeOut: [Float]
    private let filter: [Float]

    /// `file`: LavaSR's weights as made by scripts/fetch_kokoro.py (safetensors, FP16).
    public init(file: URL) throws {
        let weights = try HalfPrecisionFile(file)
        let w = Self.width, i = Self.inner
        melBank = try weights.read("mel", [1_025, Self.mels])
        // Stored as [out, in, 7]; used as [7 × in, out].
        let e = try weights.read("backbone.embed.weight", [w, Self.mels, 7])
        var embed = [Float](repeating: 0, count: e.count)
        for o in 0..<w { for m in 0..<Self.mels { for k in 0..<7 { embed[(k * Self.mels + m) * w + o] = e[(o * Self.mels + m) * 7 + k] } } }
        self.embed = embed
        embedBias = try weights.read("backbone.embed.bias", [w])
        normScale = try weights.read("backbone.norm.weight", [w]); normBias = try weights.read("backbone.norm.bias", [w])
        finalScale = try weights.read("backbone.final_layer_norm.weight", [w])
        finalBias = try weights.read("backbone.final_layer_norm.bias", [w])
        blocks = try (0..<Self.layers).map { n in
            let p = "backbone.convnext.\(n)."
            return Layer(shift: Self.transposed(try weights.read(p + "dwconv.weight", [w, 1, 7]), rows: w, columns: 7),
                         shiftBias: try weights.read(p + "dwconv.bias", [w]),
                         normScale: try weights.read(p + "norm.weight", [w]), normBias: try weights.read(p + "norm.bias", [w]),
                         a: Self.transposed(try weights.read(p + "pwconv1.weight", [i, w]), rows: i, columns: w),
                         aBias: try weights.read(p + "pwconv1.bias", [i]),
                         b: Self.transposed(try weights.read(p + "pwconv2.weight", [w, i]), rows: w, columns: i),
                         bBias: try weights.read(p + "pwconv2.bias", [w]), gamma: try weights.read(p + "gamma", [w]))
        }
        // Only the lines we use: first their loudness, then their phase.
        let full = try weights.read("head.out.weight", [2_050, w]), fullBias = try weights.read("head.out.bias", [2_050])
        let rows = Array(Self.first..<Self.last) + (Self.first..<Self.last).map { $0 + 1_025 }
        head = Self.transposed(rows.flatMap { full[($0 * w)..<(($0 + 1) * w)] }, rows: rows.count, columns: w)
        headBias = rows.map { fullBias[$0] }

        window = (0..<Self.size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(Self.size))) }
        func smooth(_ t: Double) -> Double { let t = min(1, max(0, t)); return t * t * (3 - 2 * t) }
        let lines = (Self.first..<Self.last).map { Double($0) * Double(Self.outputRate) / Double(Self.size) }
        fadeIn = lines.map { Float(smooth(($0 - 10_700) / 1_000) * (1 - smooth(($0 - 16_500) / 2_000))) }
        fadeOut = lines.map { Float(1 - smooth(($0 - 10_700) / 1_000)) }
        // Halfway points between samples: a windowed sinc, 128 neighbours.
        let half = 64
        var filter = (0..<(2 * half)).map { n -> Double in
            let x = Double(n - half) + 0.5, turn = Double.pi * x
            let sinc = sin(turn) / turn
            return sinc * Self.kaiser(x / Double(half), beta: 8)
        }
        let total = filter.reduce(0, +)
        filter = filter.map { $0 / total }
        self.filter = filter.map(Float.init)
    }

    /// 24 kHz in, twice as many samples out.
    public func process(_ input: [Float]) -> [Float] {
        guard input.contains(where: { $0 != 0 }) else { return [Float](repeating: 0, count: input.count * 2) }
        // Whole steps, with room at the end so nothing is cut off.
        let frames = max(4, (input.count * 2 + Self.hop - 1) / Self.hop + 1), length = frames * Self.hop
        let edge = (Self.size - Self.hop) / 2
        var sound = doubled(input)
        sound += [Float](repeating: 0, count: length - sound.count)
        // Mirrored at both ends.
        var padded: [Float] = (0..<edge).map { sound[edge - $0] }
        padded += sound
        padded += (0..<edge).map { sound[length - 2 - $0] }

        // The voice's spectrum, and how the model wants to see it: 80 bands, as logarithms.
        let lines = Self.size / 2 + 1, w = Self.width
        var real = [Float](repeating: 0, count: frames * lines), imaginary = real, loudness = real
        var re = [Float](repeating: 0, count: Self.size), im = re
        for f in 0..<frames {
            for n in 0..<Self.size { re[n] = padded[f * Self.hop + n] * window[n]; im[n] = 0 }
            fft.run(&re, &im)
            for k in 0..<lines {
                real[f * lines + k] = re[k]; imaginary[f * lines + k] = im[k]
                loudness[f * lines + k] = (re[k] * re[k] + im[k] * im[k]).squareRoot()
            }
        }
        let bands = Self.multiply(loudness, melBank, frames, lines, Self.mels).map { logf(max($0, 1e-5)) }

        // Each step together with the three before and after it.
        var context = [Float](repeating: 0, count: frames * 7 * Self.mels)
        for f in 0..<frames {
            for k in 0..<7 where (0..<frames).contains(f + k - 3) {
                let from = (f + k - 3) * Self.mels, to = (f * 7 + k) * Self.mels
                for m in 0..<Self.mels { context[to + m] = bands[from + m] }
            }
        }
        var x = Self.multiply(context, embed, frames, 7 * Self.mels, w, plus: embedBias)
        Self.normalize(&x, w, normScale, normBias)
        for block in blocks {
            var y = [Float](repeating: 0, count: x.count)
            y.withUnsafeMutableBufferPointer { y in
                x.withUnsafeBufferPointer { x in
                    block.shift.withUnsafeBufferPointer { shift in
                        for f in 0..<frames {
                            for k in 0..<7 where (0..<frames).contains(f + k - 3) {
                                let from = (f + k - 3) * w, to = f * w, s = k * w
                                for c in 0..<w { y[to + c] += shift[s + c] * x[from + c] }
                            }
                            for c in 0..<w { y[f * w + c] += block.shiftBias[c] }
                        }
                    }
                }
            }
            Self.normalize(&y, w, block.normScale, block.normBias)
            var wide = Self.multiply(y, block.a, frames, w, Self.inner, plus: block.aBias)
            for n in wide.indices { wide[n] *= 0.5 * (1 + erff(wide[n] * 0.70710678)) }
            let out = Self.multiply(wide, block.b, frames, Self.inner, w, plus: block.bBias)
            for f in 0..<frames { for c in 0..<w { x[f * w + c] += out[f * w + c] * block.gamma[c] } }
        }
        Self.normalize(&x, w, finalScale, finalBias)
        let count = Self.last - Self.first
        let new = Self.multiply(x, head, frames, w, 2 * count, plus: headBias)

        // Put the new top on, and turn the spectrum back into sound.
        var out = [Float](repeating: 0, count: padded.count), weight = out
        let low = Int(5_000 * Self.size / Self.outputRate), high = Int(11_000 * Self.size / Self.outputRate)
        for f in 0..<frames {
            let row = f * lines, own = (low..<high).reduce(Float(0)) { $0 + loudness[row + $1] * loudness[row + $1] }
            var added: Float = 0
            let line = f * 2 * count
            let levels = (0..<count).map { n -> Float in min(1_000, expf(new[line + n])) * fadeIn[n] }
            for level in levels { added += level * level }
            let gain = min(1, (0.3 * own / (added + 1e-12)).squareRoot())
            for k in 0..<lines { re[k] = real[row + k]; im[k] = imaginary[row + k] }
            for n in 0..<count {
                let k = Self.first + n, phase = new[line + count + n], level = levels[n] * gain
                re[k] = re[k] * fadeOut[n] + level * cosf(phase)
                im[k] = im[k] * fadeOut[n] + level * sinf(phase)
            }
            for k in Self.last..<lines { re[k] = 0; im[k] = 0 }
            // A real signal's spectrum mirrors itself; the forward transform of its conjugate is the way back.
            for k in 0..<lines { im[k] = -im[k] }
            for k in lines..<Self.size { re[k] = re[Self.size - k]; im[k] = -im[Self.size - k] }
            fft.run(&re, &im)
            for n in 0..<Self.size {
                out[f * Self.hop + n] += re[n] * window[n] / Float(Self.size)
                weight[f * Self.hop + n] += window[n] * window[n]
            }
        }
        return (0..<(input.count * 2)).map { out[edge + $0] / max(weight[edge + $0], 1e-6) }
    }

    // MARK: - Pieces

    /// Twice the sample rate without adding anything: the samples stay, and a smooth curve gives the points between.
    func doubled(_ x: [Float]) -> [Float] {
        let half = filter.count / 2
        let padded = [Float](repeating: 0, count: half) + x + [Float](repeating: 0, count: half)
        var out = [Float](repeating: 0, count: x.count * 2)
        for i in x.indices {
            var sum: Float = 0
            // The point halfway between samples i and i + 1.
            for n in filter.indices { sum += filter[n] * padded[i + 1 + n] }
            out[2 * i] = x[i]
            out[2 * i + 1] = sum
        }
        return out
    }

    private static func kaiser(_ x: Double, beta: Double) -> Double {
        func bessel(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0
            for k in 1..<40 { term *= (x / 2 / Double(k)) * (x / 2 / Double(k)); sum += term }
            return sum
        }
        return bessel(beta * max(0, 1 - x * x).squareRoot()) / bessel(beta)
    }

    private static func transposed(_ m: [Float], rows: Int, columns: Int) -> [Float] {
        var out = [Float](repeating: 0, count: m.count)
        for r in 0..<rows { for c in 0..<columns { out[c * rows + r] = m[r * columns + c] } }
        return out
    }

    private static func normalize(_ x: inout [Float], _ width: Int, _ scale: [Float], _ bias: [Float]) {
        for row in stride(from: 0, to: x.count, by: width) {
            var mean: Float = 0, spread: Float = 0
            for c in 0..<width { mean += x[row + c] }
            mean /= Float(width)
            for c in 0..<width { let d = x[row + c] - mean; spread += d * d }
            let k = 1 / (spread / Float(width) + 1e-6).squareRoot()
            for c in 0..<width { x[row + c] = (x[row + c] - mean) * k * scale[c] + bias[c] }
        }
    }

    /// [rows × inner] · [inner × columns] (+ a row to add to each).
    private static func multiply(_ a: [Float], _ b: [Float], _ rows: Int, _ inner: Int, _ columns: Int, plus bias: [Float]? = nil) -> [Float] {
        var c = [Float](repeating: 0, count: rows * columns)
        #if canImport(Accelerate)
        vDSP_mmul(a, 1, b, 1, &c, 1, vDSP_Length(rows), vDSP_Length(columns), vDSP_Length(inner))
        #else
        c.withUnsafeMutableBufferPointer { c in
            a.withUnsafeBufferPointer { a in
                b.withUnsafeBufferPointer { b in
                    for r in 0..<rows {
                        for i in 0..<inner {
                            let v = a[r * inner + i], from = i * columns, to = r * columns
                            for n in 0..<columns { c[to + n] += v * b[from + n] }
                        }
                    }
                }
            }
        }
        #endif
        if let bias {
            for r in 0..<rows { for n in 0..<columns { c[r * columns + n] += bias[n] } }
        }
        return c
    }
}

/// A plain fast Fourier transform for one power-of-two size.
struct FourierTransform {
    private let size: Int
    private let cosines, sines: [Float]
    private let order: [Int]

    init(size: Int) {
        self.size = size
        cosines = (0..<(size / 2)).map { Float(cos(2 * Double.pi * Double($0) / Double(size))) }
        sines = (0..<(size / 2)).map { Float(-sin(2 * Double.pi * Double($0) / Double(size))) }
        let bits = size.trailingZeroBitCount
        order = (0..<size).map { i in (0..<bits).reduce(0) { $0 | ((i >> $1) & 1) << (bits - 1 - $1) } }
    }

    func run(_ re: inout [Float], _ im: inout [Float]) {
        for i in 0..<size where order[i] > i { re.swapAt(i, order[i]); im.swapAt(i, order[i]) }
        re.withUnsafeMutableBufferPointer { re in
            im.withUnsafeMutableBufferPointer { im in
                var half = 1
                while half < size {
                    let step = size / (2 * half)
                    for start in stride(from: 0, to: size, by: 2 * half) {
                        for k in 0..<half {
                            let c = cosines[k * step], s = sines[k * step], p = start + k, q = p + half
                            let r = re[q] * c - im[q] * s, i = re[q] * s + im[q] * c
                            re[q] = re[p] - r; im[q] = im[p] - i
                            re[p] += r; im[p] += i
                        }
                    }
                    half *= 2
                }
            }
        }
    }
}

/// Reads a safetensors file of FP16 numbers. (Swift's Float16 doesn't exist on Intel, which simulators may build for.)
struct HalfPrecisionFile {
    private let data: Data
    private let start: Int
    private let entries: [String: (shape: [Int], from: Int, to: Int)]

    init(_ url: URL) throws {
        data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count > 8 else { throw VoiceUpscaler.Problem.damagedFile }
        let header = data.prefix(8).reversed().reduce(0) { $0 << 8 | UInt64($1) }
        guard header < UInt64(data.count - 8), header < 1_000_000,
              let json = try? JSONSerialization.jsonObject(with: data.subdata(in: 8..<(8 + Int(header)))) as? [String: Any]
        else { throw VoiceUpscaler.Problem.damagedFile }
        start = 8 + Int(header)
        var entries: [String: (shape: [Int], from: Int, to: Int)] = [:]
        for (name, value) in json {
            guard let value = value as? [String: Any], value["dtype"] as? String == "F16",
                  let shape = value["shape"] as? [Int], let offsets = value["data_offsets"] as? [Int], offsets.count == 2 else { continue }
            entries[name] = (shape, offsets[0], offsets[1])
        }
        self.entries = entries
    }

    func read(_ name: String, _ shape: [Int]) throws -> [Float] {
        let count = shape.reduce(1, *)
        guard let entry = entries[name], entry.shape == shape, entry.from >= 0, entry.to - entry.from == count * 2,
              start + entry.to <= data.count else { throw VoiceUpscaler.Problem.damagedFile }
        let bytes = [UInt8](data.subdata(in: (start + entry.from)..<(start + entry.to)))
        return (0..<count).map { i in
            let low = UInt16(bytes[2 * i]), high = UInt16(bytes[2 * i + 1])
            return Self.float(high << 8 | low)
        }
    }

    static func float(_ half: UInt16) -> Float {
        let sign = UInt32(half & 0x8000) << 16, exponent = UInt32(half >> 10) & 31, fraction = UInt32(half & 1_023)
        if exponent == 0 { return (sign == 0 ? 1 : -1) * Float(fraction) / 16_777_216 }
        return Float(bitPattern: sign | (exponent == 31 ? 255 : exponent + 112) << 23 | fraction << 13)
    }
}
