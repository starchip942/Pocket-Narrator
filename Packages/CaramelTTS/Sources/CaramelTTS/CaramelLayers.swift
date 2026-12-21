import Foundation
import MLX

/// The weights by name, so a missing or misshapen one is an error, not a crash.
struct CaramelWeights {
    let arrays: [String: MLXArray]

    init(url: URL) throws {
        // MLX reads a cut-off file without complaint and the voice babbles, so check that the whole file is there.
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let head = try file.read(upToCount: 8), head.count == 8 else { throw CaramelError.damagedModel(url.lastPathComponent) }
        let headerSize = head.reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard headerSize < 10_000_000, let header = try file.read(upToCount: Int(headerSize)), header.count == Int(headerSize),
              let entries = try? JSONSerialization.jsonObject(with: header) as? [String: Any] else {
            throw CaramelError.damagedModel(url.lastPathComponent)
        }
        let end = entries.values.compactMap { (($0 as? [String: Any])?["data_offsets"] as? [NSNumber])?.last?.uint64Value }.max() ?? 0
        guard try file.seekToEnd() >= 8 + headerSize + end else { throw CaramelError.damagedModel(url.lastPathComponent) }
        arrays = try loadArrays(url: url)
    }

    func get(_ name: String, _ shape: [Int]? = nil) throws -> MLXArray {
        guard let array = arrays[name], shape == nil || array.shape == shape! else { throw CaramelError.damagedModel(name) }
        return array
    }
}

public enum CaramelError: LocalizedError {
    case damagedModel(String)
    case noAudio

    public var errorDescription: String? {
        switch self {
        case .damagedModel: return "Caramel 2's files are damaged or incomplete. Delete it in Settings > Downloaded Models and download it again."
        case .noAudio: return "The voice didn't produce any audio for this text."
        }
    }
}

struct Linear {
    let weight: MLXArray // already transposed: [in, out]
    let bias: MLXArray?

    init(_ w: CaramelWeights, _ name: String, _ input: Int, _ output: Int, bias: Bool) throws {
        weight = try w.get(name + ".weight", [output, input]).T
        self.bias = bias ? try w.get(name + ".bias", [output]) : nil
    }

    /// Several projections of the same input as one multiplication, which is faster on Apple GPUs.
    init(joining names: [(String, Int)], _ w: CaramelWeights, _ input: Int) throws {
        weight = concatenated(try names.map { try w.get($0.0 + ".weight", [$0.1, input]) }, axis: 0).T
        bias = nil
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        let y = matmul(x, weight)
        return bias.map { y + $0 } ?? y
    }
}

func silu(_ x: MLXArray) -> MLXArray { x * sigmoid(x) }

/// Rotary positions, computed once in full precision.
struct RotaryTable {
    let cos, sin: MLXArray

    init(headDim: Int, theta: Double, factors: [Double], length: Int) {
        var c = [Float](), s = [Float]()
        c.reserveCapacity(length * headDim); s.reserveCapacity(length * headDim)
        let inverse = (0..<(headDim / 2)).map { i -> Double in
            let power = pow(theta, Double(2 * i) / Double(headDim))
            return 1 / (factors[i] * power)
        }
        for position in 0..<length {
            let angles = inverse.map { Double(position) * $0 }
            for _ in 0..<2 { for a in angles { c.append(Float(Foundation.cos(a))); s.append(Float(Foundation.sin(a))) } }
        }
        cos = MLXArray(c, [length, headDim])
        sin = MLXArray(s, [length, headDim])
    }

    typealias Slice = (cos: MLXArray, sin: MLXArray)
    func slice(_ length: Int, from offset: Int) -> Slice { (cos[offset..<(offset + length)], sin[offset..<(offset + length)]) }
    func at(_ position: MLXArray) -> Slice {
        (take(cos, position, axis: 0).reshaped([1, 1, 1, -1]), take(sin, position, axis: 0).reshaped([1, 1, 1, -1]))
    }

    static func apply(_ x: MLXArray, _ r: Slice) -> MLXArray {
        let f = x.asType(.float32), half = f.dim(-1) / 2
        let rotated = concatenated([-f[.ellipsis, half...], f[.ellipsis, ..<half]], axis: -1)
        return (f * r.cos + rotated * r.sin).asType(x.dtype)
    }
}

struct Block {
    let attentionNorm, mlpNorm: MLXArray
    let qkv, attentionOut, gateUp, down: Linear
    let heads, kvHeads, headDim, inner: Int
    let eps: Float

    init(_ w: CaramelWeights, _ name: String, hidden: Int, inner: Int, heads: Int, kvHeads: Int, headDim: Int, eps: Float) throws {
        (self.heads, self.kvHeads, self.headDim, self.inner, self.eps) = (heads, kvHeads, headDim, inner, eps)
        attentionNorm = try w.get(name + ".input_layernorm.weight", [hidden])
        mlpNorm = try w.get(name + ".post_attention_layernorm.weight", [hidden])
        let a = name + ".self_attn.", m = name + ".mlp."
        qkv = try Linear(joining: [(a + "q_proj", heads * headDim), (a + "k_proj", kvHeads * headDim), (a + "v_proj", kvHeads * headDim)], w, hidden)
        attentionOut = try Linear(w, a + "o_proj", heads * headDim, hidden, bias: false)
        gateUp = try Linear(joining: [(m + "gate_proj", inner), (m + "up_proj", inner)], w, hidden)
        down = try Linear(w, m + "down_proj", inner, hidden, bias: false)
    }

    var weights: [MLXArray] { [attentionNorm, mlpNorm, qkv.weight, attentionOut.weight, gateUp.weight, down.weight] }

    private func project(_ x: MLXArray, _ rope: RotaryTable.Slice?) -> (MLXArray, MLXArray, MLXArray) {
        let b = x.dim(0), l = x.dim(1), q = heads * headDim, kv = kvHeads * headDim
        let all = qkv(MLXFast.rmsNorm(x, weight: attentionNorm, eps: eps))
        func split(_ from: Int, _ width: Int, _ n: Int) -> MLXArray {
            all[.ellipsis, from..<(from + width)].reshaped([b, l, n, headDim]).transposed(0, 2, 1, 3)
        }
        let queries = split(0, q, heads), keys = split(q, kv, kvHeads), values = split(q + kv, kv, kvHeads)
        guard let rope else { return (queries, keys, values) }
        return (RotaryTable.apply(queries, rope), RotaryTable.apply(keys, rope), values)
    }

    private func finish(_ x: MLXArray, _ q: MLXArray, _ k: MLXArray, _ v: MLXArray,
                        _ mask: MLXFast.ScaledDotProductAttentionMaskMode) -> MLXArray {
        let out = MLXFast.scaledDotProductAttention(queries: q, keys: k, values: v, scale: 1 / Float(headDim).squareRoot(), mask: mask)
        let h = x + attentionOut(out.transposed(0, 2, 1, 3).reshaped([x.dim(0), x.dim(1), heads * headDim]))
        let gu = gateUp(MLXFast.rmsNorm(h, weight: mlpNorm, eps: eps))
        return h + down(silu(gu[.ellipsis, ..<inner]) * gu[.ellipsis, inner...])
    }

    /// A whole stretch at once. `past`: the voice's own keys and values, which come first.
    func callAsFunction(_ x: MLXArray, rope: RotaryTable.Slice?, causal: Bool, past: (MLXArray, MLXArray)? = nil) -> (MLXArray, MLXArray, MLXArray) {
        let (q, newKeys, newValues) = project(x, rope)
        var k = newKeys, v = newValues
        if let past {
            k = concatenated([past.0, k], axis: 2)
            v = concatenated([past.1, v], axis: 2)
        }
        return (finish(x, q, k, v, causal ? .causal : .none), k, v)
    }

    /// One position, written into a cache of fixed size (so the step can be compiled once).
    func step(_ x: MLXArray, rope: RotaryTable.Slice?, keys: MLXArray, values: MLXArray, here: MLXArray, mask: MLXArray)
        -> (MLXArray, MLXArray, MLXArray) {
        let (q, k, v) = project(x, rope)
        let newKeys = which(here, k, keys), newValues = which(here, v, values)
        return (finish(x, q, newKeys, newValues, .array(mask)), newKeys, newValues)
    }
}

struct Stack {
    let blocks: [Block]
    let norm: MLXArray
    let eps: Float
    let rope: RotaryTable?

    init(_ w: CaramelWeights, _ name: String, layers: Int, hidden: Int, inner: Int, heads: Int, kvHeads: Int, headDim: Int,
         eps: Float, rope: RotaryTable?) throws {
        blocks = try (0..<layers).map {
            try Block(w, "\(name).layers.\($0)", hidden: hidden, inner: inner, heads: heads, kvHeads: kvHeads, headDim: headDim, eps: eps)
        }
        norm = try w.get(name + ".norm.weight", [hidden])
        self.eps = eps
        self.rope = rope
    }

    var weights: [MLXArray] { [norm] + blocks.flatMap(\.weights) }

    func callAsFunction(_ input: MLXArray, causal: Bool, past: (keys: MLXArray, values: MLXArray)? = nil, offset: Int = 0)
        -> (out: MLXArray, keys: [MLXArray], values: [MLXArray]) {
        let r = rope?.slice(input.dim(1), from: offset)
        var x = input
        var keys: [MLXArray] = [], values: [MLXArray] = []
        for (i, block) in blocks.enumerated() {
            let (y, k, v) = block(x, rope: r, causal: causal, past: past.map { ($0.keys[i], $0.values[i]) })
            x = y; keys.append(k); values.append(v)
        }
        return (MLXFast.rmsNorm(x, weight: norm, eps: eps), keys, values)
    }

    func step(_ input: MLXArray, keys: ArraySlice<MLXArray>, values: ArraySlice<MLXArray>, position: MLXArray, here: MLXArray, mask: MLXArray)
        -> (out: MLXArray, keys: [MLXArray], values: [MLXArray]) {
        let r = rope?.at(position)
        var x = input
        var newKeys: [MLXArray] = [], newValues: [MLXArray] = []
        for (i, block) in blocks.enumerated() {
            let (y, k, v) = block.step(x, rope: r, keys: keys[keys.startIndex + i], values: values[values.startIndex + i], here: here, mask: mask)
            x = y; newKeys.append(k); newValues.append(v)
        }
        return (MLXFast.rmsNorm(x, weight: norm, eps: eps), newKeys, newValues)
    }
}
