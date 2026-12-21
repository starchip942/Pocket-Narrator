#if os(Linux)
import MLX

/// mlx-swift leaves its MLXFast functions out on Linux. These plain versions of the two we use let the model be
/// tested there; Apple devices use the real ones.
enum MLXFast {
    enum ScaledDotProductAttentionMaskMode { case none, causal, array(MLXArray) }

    static func rmsNorm(_ x: MLXArray, weight: MLXArray, eps: Float) -> MLXArray {
        let f = x.asType(.float32)
        let scale = rsqrt((f * f).mean(axis: -1, keepDims: true) + eps)
        return (f * scale * weight.asType(.float32)).asType(x.dtype)
    }

    static func scaledDotProductAttention(queries q: MLXArray, keys k: MLXArray, values v: MLXArray, scale: Float,
                                          mask: ScaledDotProductAttentionMaskMode) -> MLXArray {
        let times = q.dim(1) / k.dim(1)
        let keys = repeated(k, count: times, axis: 1), values = repeated(v, count: times, axis: 1)
        var scores = matmul(q.asType(.float32) * scale, keys.asType(.float32).transposed(0, 1, 3, 2))
        switch mask {
        case .none: break
        case .array(let m): scores = scores + m.asType(.float32)
        case .causal:
            let rows = q.dim(2), columns = k.dim(2)
            let row = MLXArray(Int32(0)..<Int32(rows)).reshaped([rows, 1]) + Int32(columns - rows)
            let column = MLXArray(Int32(0)..<Int32(columns)).reshaped([1, columns])
            scores = which(column .<= row, scores, MLXArray(-Float.infinity))
        }
        return matmul(softmax(scores, axis: -1), values.asType(.float32)).asType(q.dtype)
    }
}
#endif
