import Foundation
import MLX

/// Turns Caramel's latents into 48 kHz sound: causal convolutions that grow the signal 960 times in six steps.
struct CaramelVocoder {
    private struct Residual { let a0, w1, b1, a2, w3, b3: MLXArray; let groups, dilation: Int }
    private struct Stage { let scale, shift, upA, upW, upB: MLXArray; let stride, trim: Int; let residuals: [Residual] }

    private let in0W, in0B, in1W, in1B, outA, outW, outB: MLXArray
    private let stages: [Stage]

    init(_ w: CaramelWeights, rates: [Int]) throws {
        in0W = try w.get("in0.w"); in0B = try w.get("in0.b"); in1W = try w.get("in1.w"); in1B = try w.get("in1.b")
        outA = try w.get("out.a"); outW = try w.get("out.w"); outB = try w.get("out.b")
        stages = try rates.enumerated().map { i, stride in
            let b = "b\(i)."
            return Stage(scale: try w.get(b + "sr_scale"), shift: try w.get(b + "sr_bias"), upA: try w.get(b + "up_a"),
                         upW: try w.get(b + "up_w"), upB: try w.get(b + "up_b"), stride: stride,
                         trim: (stride + 1) / 2 * 2 - stride % 2,
                         residuals: try [1, 3, 9].enumerated().map { j, dilation in
                let r = "\(b)r\(j)."
                let w1 = try w.get(r + "w1")
                return Residual(a0: try w.get(r + "a0"), w1: w1, b1: try w.get(r + "b1"), a2: try w.get(r + "a2"),
                                w3: try w.get(r + "w3"), b3: try w.get(r + "b3"), groups: w1.dim(0), dilation: dilation)
            })
        }
    }

    private static func snake(_ x: MLXArray, _ a: MLXArray) -> MLXArray {
        let s = sin(a * x)
        return x + (1 / (a + 1e-9)) * (s * s)
    }

    private static func causal(_ x: MLXArray, _ w: MLXArray, _ b: MLXArray, pad: Int, dilation: Int = 1, groups: Int = 1) -> MLXArray {
        let input = pad > 0 ? padded(x, widths: [0, [pad, 0], 0]) : x
        return conv1d(input, w, dilation: dilation, groups: groups) + b
    }

    /// [1, frames, 64] → samples. Evaluated stage by stage, which keeps memory low.
    func decode(_ latents: MLXArray, errors: ErrorBox) throws -> [Float] {
        var x = Self.causal(latents.asType(.float32), in0W, in0B, pad: 6, groups: in0W.dim(0))
        x = Self.causal(x, in1W, in1B, pad: 0)
        for s in stages {
            x = convTransposed1d(Self.snake(x * s.scale + s.shift, s.upA), s.upW, stride: s.stride)
            if s.trim > 0 { x = x[0..., ..<(x.dim(1) - s.trim), 0...] }
            x = x + s.upB
            for r in s.residuals {
                let y = Self.causal(Self.snake(x, r.a0), r.w1, r.b1, pad: 6 * r.dilation, dilation: r.dilation, groups: r.groups)
                x = x + Self.causal(Self.snake(y, r.a2), r.w3, r.b3, pad: 0)
            }
            eval(x)
        }
        x = tanh(Self.causal(Self.snake(x, outA), outW, outB, pad: 6))
        x = x.reshaped([-1])
        eval(x)
        try errors.check()
        return x.asArray(Float.self)
    }
}
