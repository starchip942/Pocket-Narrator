import Foundation
import MLX
import TTSCore

/// Caramel 2: text → 48 kHz speech, 160 ms at a time. A language model decides what comes next, a small flow model
/// turns that into sound features, and the vocoder makes them audible.
public final class CaramelModel: @unchecked Sendable {
    public static let sampleRate = 48_000

    private struct Config: Decodable {
        struct Backbone: Decodable {
            let vocab_size, hidden_size, intermediate_size, num_layers, num_heads, num_kv_heads, head_dim: Int
            let rms_eps, rope_theta: Double
            let max_pos, rope_orig_max_pos: Int
            let rope_short_factor, rope_long_factor: [Double]
            let residual_layers: Int
            let residual_no_rope: Bool
        }
        struct Part: Decodable { let hidden_size, intermediate_size, num_layers, num_heads, head_dim: Int }
        let patch_size, feat_dim, max_length, fsq_dim, fsq_scale: Int
        let backbone: Backbone
        let encoder, flow: Part
        let vocoder_rates: [Int]
    }

    private struct Voice { let baseKeys, baseValues, residualKeys, residualValues: MLXArray; let timbre: [Float] }

    private let config: Config
    private let tokenizer: CaramelTokenizer
    private let voices: [CaramelVoice.Speaker: Voice]
    private let vocoder: CaramelVocoder
    private let embedding: MLXArray
    private let base, residual, encoder, decoder: Stack
    private let encoderIn, encoderToBase, quantizeIn, quantizeOut, fusion, stopProjection, stopHead: Linear
    private let baseToFlow, residualToFlow, flowIn, flowCondition, flowOut: Linear
    private let time1, time2, delta1, delta2: Linear
    private let special: MLXArray

    /// Compiled steps, by cache size and number of takes.
    private var flowSteps: [Int: ([MLXArray]) -> [MLXArray]] = [:]
    private var nextSteps: [[Int]: ([MLXArray]) -> [MLXArray]] = [:]

    /// `directory` holds config.json, tokenizer.json, model.safetensors, vocoder.safetensors and voices.safetensors.
    /// Loads on the CPU: iOS closes an app that uses the GPU in the background, and loading can't be interrupted.
    public static func load(directory: URL) throws -> CaramelModel {
        try withError { try Device.withDefaultDevice(.cpu) { try CaramelModel(directory: directory) } }
    }

    private init(directory: URL) throws {
        func file(_ name: String) -> URL { directory.appendingPathComponent(name) }
        let c = try JSONDecoder().decode(Config.self, from: Data(contentsOf: file("config.json")))
        config = c
        tokenizer = try CaramelTokenizer(json: Data(contentsOf: file("tokenizer.json")))
        let b = c.backbone, eps = Float(b.rms_eps), d = c.flow.hidden_size, e = c.encoder.hidden_size
        guard b.rope_long_factor.count == b.head_dim / 2, b.rope_short_factor.count == b.head_dim / 2, b.max_pos == b.rope_orig_max_pos
        else { throw CaramelError.damagedModel("config.json") }

        let w = try CaramelWeights(url: file("model.safetensors"))
        // One spare step past the end: the last position can be written but is never read.
        let rope = RotaryTable(headDim: b.head_dim, theta: b.rope_theta, factors: b.rope_short_factor, length: c.max_length)
        let local = RotaryTable(headDim: c.flow.head_dim, theta: b.rope_theta, factors: b.rope_short_factor, length: 64)
        func stack(_ name: String, _ layers: Int, _ hidden: Int, _ inner: Int, _ heads: Int, _ headDim: Int, _ rope: RotaryTable?) throws -> Stack {
            try Stack(w, name, layers: layers, hidden: hidden, inner: inner, heads: heads, kvHeads: b.num_kv_heads, headDim: headDim, eps: eps, rope: rope)
        }
        embedding = try w.get("base_lm.embed_tokens.weight", [b.vocab_size, b.hidden_size])
        base = try stack("base_lm", b.num_layers, b.hidden_size, b.intermediate_size, b.num_heads, b.head_dim, rope)
        residual = try stack("residual_lm", b.residual_layers, b.hidden_size, b.intermediate_size, b.num_heads, b.head_dim, b.residual_no_rope ? nil : rope)
        encoder = try stack("feat_encoder.encoder", c.encoder.num_layers, e, c.encoder.intermediate_size, c.encoder.num_heads, c.encoder.head_dim, local)
        decoder = try stack("feat_decoder.estimator.decoder", c.flow.num_layers, d, c.flow.intermediate_size, c.flow.num_heads, c.flow.head_dim, local)
        special = try w.get("feat_encoder.special_token", [1, 1, 1, e])
        encoderIn = try Linear(w, "feat_encoder.in_proj", c.feat_dim, e, bias: true)
        encoderToBase = try Linear(w, "enc_to_lm_proj", e, b.hidden_size, bias: true)
        quantizeIn = try Linear(w, "fsq_layer.in_proj", b.hidden_size, c.fsq_dim, bias: true)
        quantizeOut = try Linear(w, "fsq_layer.out_proj", c.fsq_dim, b.hidden_size, bias: true)
        fusion = try Linear(w, "fusion_concat_proj", b.hidden_size * 2, b.hidden_size, bias: true)
        stopProjection = try Linear(w, "stop_proj", b.hidden_size, b.hidden_size, bias: true)
        stopHead = try Linear(w, "stop_head", b.hidden_size, 2, bias: false)
        baseToFlow = try Linear(w, "lm_to_dit_proj", b.hidden_size, d, bias: true)
        residualToFlow = try Linear(w, "res_to_dit_proj", b.hidden_size, d, bias: true)
        let f = "feat_decoder.estimator."
        flowIn = try Linear(w, f + "in_proj", c.feat_dim, d, bias: true)
        flowCondition = try Linear(w, f + "cond_proj", c.feat_dim, d, bias: true)
        flowOut = try Linear(w, f + "out_proj", d, c.feat_dim, bias: true)
        time1 = try Linear(w, f + "time_mlp.linear_1", d, d, bias: true)
        time2 = try Linear(w, f + "time_mlp.linear_2", d, d, bias: true)
        delta1 = try Linear(w, f + "delta_time_mlp.linear_1", d, d, bias: true)
        delta2 = try Linear(w, f + "delta_time_mlp.linear_2", d, d, bias: true)
        vocoder = try CaramelVocoder(CaramelWeights(url: file("vocoder.safetensors")), rates: c.vocoder_rates)

        let v = try CaramelWeights(url: file("voices.safetensors"))
        var found: [CaramelVoice.Speaker: Voice] = [:]
        for speaker in CaramelVoice.Speaker.allCases {
            let k = speaker.key + "."
            found[speaker] = Voice(baseKeys: try v.get(k + "bk"), baseValues: try v.get(k + "bv"), residualKeys: try v.get(k + "rk"),
                                   residualValues: try v.get(k + "rv"), timbre: try v.get(k + "vec").asType(.float32).asArray(Float.self))
        }
        voices = found
        // Read everything in now, so the first reading doesn't wait for it.
        for s in [base, residual, encoder, decoder] { eval(s.weights) }
        eval(embedding, rope.cos, rope.sin, local.cos, local.sin)
    }

    /// Gives MLX's spare buffers back to the system (after the model is let go).
    public static func freeMemory() { Memory.clearCache() }

    // MARK: - Speaking

    /// One part of a reading. `takes`: how many versions to make at once; the cleanest is kept. Throws
    /// `CancellationError` at the next 160 ms step after the task is cancelled.
    public func speak(_ text: String, speaker: CaramelVoice.Speaker, takes: Int = 1, steps: Int = 16,
                      seed: UInt64 = 697) throws -> [Float] {
        defer { Memory.clearCache() } // parts differ in length, so their buffers can't be used again
        let voice = voices[speaker]!
        var candidates = try withError { try generate(text, voice, takes: max(1, min(4, takes)), steps: steps, seed: seed, errors: $0) }
        // About 1 in 30 versions rambles on or drags: make another one, at most twice, and keep the best.
        func fine(_ take: (MLXArray, Bool)) -> Bool {
            take.1 && CaramelVoice.isNormalPace(text, seconds: Double(take.0.dim(1)) * 0.04)
        }
        for again in 1...2 where !candidates.contains(where: fine) {
            candidates += try withError { try generate(text, voice, takes: 1, steps: steps, seed: seed + 100 * UInt64(again), errors: $0) }
        }
        var made: [CaramelTake] = []
        for (latents, stopped) in candidates {
            try Task.checkCancellation()
            try withError { errors in
                let audio = try vocoder.decode(latents, errors: errors), plain = latents.asType(.float32).reshaped([-1])
                eval(plain)
                try errors.check()
                made.append(CaramelTake(latents: plain.asArray(Float.self), audio: audio, stopped: stopped && fine((latents, stopped))))
            }
        }
        guard let best = try CaramelTake.best(of: made, timbre: voice.timbre), !best.audio.isEmpty else { throw CaramelError.noAudio }
        return VoiceMastering.master(best.audio)
    }

    /// How random each version is (1 in the original), and how strongly each flow step follows the text (1.25 rising to
    /// 1.8 in the original). With the original's values about 1 version in 10 came out slurred, creaky or with an odd
    /// melody; with these, none of 48 did (docs/PRO-MODELS.md). Less randomness than 0.85 makes it drag.
    static let randomness: Float = 0.9
    static let guidance = 2.0

    /// The time steps and guidance of the flow model. The first step is skipped, as in the original.
    static func schedule(steps: Int) -> (times: [Double], weights: [Double], first: Int) {
        let times = (0...steps).map { i -> Double in
            let t = 1 - Double(i) / Double(steps)
            return t + (Foundation.cos(.pi / 2 * t) - 1 + t)
        }
        let first = max(1, Int(Double(steps + 1) * 0.04))
        return (times, (0..<steps).map { $0 < first ? 0 : guidance }, first)
    }

    private func timeEmbedding(_ t: Double) -> MLXArray {
        let half = config.flow.hidden_size / 2
        // Types spelled out: on a busy build machine the compiler gave up working them out.
        let longest: Double = log(10_000), last = Double(half - 1)
        let angles: [Double] = (0..<half).map { (i: Int) -> Double in 1_000 * t * exp(-Double(i) * longest / last) }
        return MLXArray((angles.map(Foundation.sin) + angles.map(Foundation.cos)).map(Float.init), [1, config.flow.hidden_size]).asType(.bfloat16)
    }

    /// One flow step for `takes` versions, with and without the text side by side.
    private func flowStep(_ takes: Int) -> ([MLXArray]) -> [MLXArray] {
        if let made = flowSteps[takes] { return made }
        let step = compile { [flowIn, flowOut, decoder, d = config.flow.hidden_size] (a: [MLXArray]) -> [MLXArray] in
            let x = a[0], both = a[1], time = a[2], condition = a[3], weight = a[4], dt = a[5]
            let xp = flowIn(x)
            let sequence = concatenated([both, broadcast(time, to: [2 * takes, 1, d]), condition, concatenated([xp, xp], axis: 0)], axis: 1)
            let velocity = flowOut(decoder(sequence, causal: false).out[0..., (condition.dim(1) + both.dim(1) + 1)..., 0...])
            let with = velocity[..<takes], without = velocity[takes...]
            let p = with.asType(.float32).reshaped([takes, -1]), n = without.asType(.float32).reshaped([takes, -1])
            let scale = (p * n).sum(axis: 1, keepDims: true) / ((n * n).sum(axis: 1, keepDims: true) + 1e-8)
            let start = without * scale.reshaped([takes, 1, 1]).asType(with.dtype)
            let guided = start + (weight * (with - start).asType(.float32)).asType(with.dtype)
            return [x - dt.asType(x.dtype) * guided]
        }
        flowSteps[takes] = step
        return step
    }

    private func quantized(_ x: MLXArray) -> MLXArray {
        let scale = Float(config.fsq_scale)
        return quantizeOut(round(tanh(quantizeIn(x)) * scale) / scale)
    }

    /// Feeds the last 160 ms back in and works out what comes next. Returns [stop, base, residual, caches...].
    private func nextStep(cache length: Int, takes: Int) -> ([MLXArray]) -> [MLXArray] {
        if let made = nextSteps[[length, takes]] { return made }
        let nb = base.blocks.count, nr = residual.blocks.count
        let step = compile { [unowned self] (a: [MLXArray]) -> [MLXArray] in
            let hidden = a[0], sound = a[1], position = a[2], caches = a[3...]
            let stop = argMax(stopHead(silu(stopProjection(hidden))), axis: -1)
            let h = encoderIn(sound)
            let mark = broadcast(special.asType(h.dtype).reshaped([1, 1, -1]), to: [takes, 1, h.dim(-1)])
            let heard = encoderToBase(encoder(concatenated([mark, h], axis: 1), causal: false).out[0..., 0, 0...]).expandedDimensions(axis: 1)
            let index = MLXArray(Int32(0)..<Int32(length))
            let mask = which(index .<= position, MLXArray(Float(0)), MLXArray(Float(-1e9))).asType(.bfloat16).reshaped([1, 1, 1, length])
            let here = (index .== position).reshaped([1, 1, length, 1])
            func part(_ from: Int, _ count: Int) -> ArraySlice<MLXArray> { caches[(caches.startIndex + from)..<(caches.startIndex + from + count)] }
            let b = base.step(heard, keys: part(0, nb), values: part(nb, nb), position: position, here: here, mask: mask)
            let q = quantized(b.out)
            let r = residual.step(fusion(concatenated([q, heard], axis: -1)), keys: part(2 * nb, nr), values: part(2 * nb + nr, nr),
                                  position: position, here: here, mask: mask)
            return [stop, q[0..., 0, 0...], r.out[0..., 0, 0...]] + b.keys + b.values + r.keys + r.values
        }
        nextSteps[[length, takes]] = step
        return step
    }

    private func generate(_ text: String, _ voice: Voice, takes: Int, steps: Int, seed: UInt64, errors: ErrorBox) throws
        -> [(MLXArray, Bool)] {
        let ids = tokenizer.encode(CaramelVoice.prompt(text)) + [CaramelTokenizer.audioStart]
        let voiceLength = voice.baseKeys.dim(3), prefix = voiceLength + ids.count
        // At most six steps per token: a reading that goes on longer has lost its way.
        var most = min(4_096, 6 * (ids.count - 1) + 10, CaramelVoice.mostSteps(for: text)), length = 512
        while length < prefix + most + 4 { length *= 2 }
        length = min(length, config.max_length)
        guard prefix + 8 < length else { throw CaramelError.noAudio }
        most = min(most, length - prefix - 1)

        // The text, right after the voice's own recording (kept as keys and values).
        let words = embedding[MLXArray(ids.map(Int32.init))].expandedDimensions(axis: 0)
        let b = base(words, causal: true, past: (voice.baseKeys, voice.baseValues), offset: voiceLength)
        let r = residual(fusion(concatenated([b.out, MLXArray.zeros(like: b.out)], axis: -1)), causal: true,
                         past: (voice.residualKeys, voice.residualValues), offset: voiceLength)
        func last(_ x: MLXArray) -> MLXArray { repeated(x[0..., -1, 0...], count: takes, axis: 0) }
        var hidden = last(b.out), fine = last(r.out)
        var caches = (b.keys + b.values + r.keys + r.values).map {
            repeated(padded($0, widths: [0, 0, [0, length - prefix], 0]), count: takes, axis: 0)
        }
        let p = config.patch_size, dim = config.feat_dim, d = config.flow.hidden_size
        var before = MLXArray.zeros([takes, p, dim], dtype: .bfloat16)
        let noise = concatenated((0..<takes).map { take -> MLXArray in
            MLXRandom.seed(seed + UInt64(take))
            return MLXRandom.normal([most, 1, p, dim], dtype: .bfloat16) * MLXArray(Self.randomness).asType(.bfloat16)
        }, axis: 1)

        let plan = Self.schedule(steps: steps)
        let still = delta2(silu(delta1(timeEmbedding(0))))
        let times = plan.times.dropLast().map { (time2(silu(time1(timeEmbedding($0)))) + still).expandedDimensions(axis: 0) }
        let weights = plan.weights.map { MLXArray(Float($0)) }
        let deltas = (0..<steps).map { MLXArray(Float(plan.times[$0] - plan.times[$0 + 1])) }
        eval([hidden, fine, noise] + caches + times)
        try errors.check()

        let flow = flowStep(takes), next = nextStep(cache: length, takes: takes)
        var made = [[MLXArray]](repeating: [], count: takes)
        var done = [Bool](repeating: false, count: takes)
        var ends: [Int] = []
        var limit = most
        for i in 0..<most {
            try Task.checkCancellation()
            let guide = concatenated([baseToFlow(hidden), residualToFlow(fine)], axis: -1).reshaped([takes, 2, d])
            let both = concatenated([guide, MLXArray.zeros(like: guide)], axis: 0)
            let c = flowCondition(before), condition = concatenated([c, c], axis: 0)
            var x = noise[i]
            for j in plan.first..<steps { x = flow([x, both, times[j], condition, weights[j], deltas[j]])[0] }
            let out = next([hidden, x, MLXArray(Int32(prefix + i))] + caches)
            hidden = out[1]; fine = out[2]; caches = Array(out[3...]); before = x
            let stop = out[0].asType(.int32)
            eval([stop, hidden, fine, x] + caches)
            // After an MLX error the arrays are empty, and reading one would crash the app.
            try errors.check()
            let stops = stop.asArray(Int32.self)
            for take in 0..<takes where !done[take] {
                made[take].append(x[take..<(take + 1)])
                if i > 2, stops[take] == 1 { done[take] = true; ends.append(i + 1) }
            }
            if done.allSatisfy({ $0 }) { break }
            // Once half have finished, one that rambles on isn't worth waiting for.
            if ends.count >= (takes + 1) / 2, takes > 1 {
                let sorted = ends.sorted(), middle = Double(sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
                limit = min(most, Int(middle * 1.35) + 4)
            }
            if i + 1 >= limit { break }
        }
        return zip(made, done).map { (concatenated($0, axis: 1), $1) }
    }
}
