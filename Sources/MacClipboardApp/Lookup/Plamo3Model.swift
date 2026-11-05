#if arch(arm64) && canImport(MLXLLM)
import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXNN

// Built with PLaMo. Port of modeling_plamo_mlx.py shipped with pfnet/plamo-3-translate-*-MLX-4bit
// (PLaMo Community License; portions adapted from mlx-lm, MIT License © Apple Inc.).
// See XcodeSupport/AppStore/AdditionalNotices.
// mlx-swift-lm has no "plamo3" model type, so the app registers this one itself.
// Dtype casts mirror the Python source, which matches HF rounding behavior.

struct Plamo3Configuration: Decodable, Sendable {
    struct RoPEFrequencies: Decodable, Sendable {
        let full: [Float]
        let local: [Float]
    }

    let hiddenSize: Int
    let hiddenLayers: Int
    let intermediateSize: Int
    let attentionHeads: Int
    let kvHeads: Int
    let headDim: Int
    let rmsNormEps: Float
    let vocabularySize: Int
    let windowSize: Int
    let slidingWindowPattern: Int
    let ropeScalingFactor: Float?
    let ropeInverseFrequencies: RoPEFrequencies
    let tieWordEmbeddings: Bool
    let scaleEmbedding: Bool

    enum CodingKeys: String, CodingKey {
        case hiddenSize = "hidden_size"
        case hiddenLayers = "num_hidden_layers"
        case intermediateSize = "intermediate_size"
        case attentionHeads = "num_attention_heads"
        case kvHeads = "num_key_value_heads"
        case headDim = "head_dim"
        case rmsNormEps = "rms_norm_eps"
        case vocabularySize = "vocab_size"
        case windowSize = "window_size"
        case slidingWindow = "sliding_window"
        case slidingWindowPattern = "sliding_window_pattern"
        case ropeScalingFactor = "rope_scaling_factor"
        case ropeInverseFrequencies = "plamo_rope_inv_freq"
        case tieWordEmbeddings = "tie_word_embeddings"
        case scaleEmbedding = "scale_embedding"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hiddenSize = try container.decode(Int.self, forKey: .hiddenSize)
        hiddenLayers = try container.decode(Int.self, forKey: .hiddenLayers)
        intermediateSize = try container.decode(Int.self, forKey: .intermediateSize)
        attentionHeads = try container.decode(Int.self, forKey: .attentionHeads)
        kvHeads = try container.decode(Int.self, forKey: .kvHeads)
        headDim = try container.decode(Int.self, forKey: .headDim)
        rmsNormEps = try container.decodeIfPresent(Float.self, forKey: .rmsNormEps) ?? 1e-6
        vocabularySize = try container.decode(Int.self, forKey: .vocabularySize)
        windowSize = try container.decodeIfPresent(Int.self, forKey: .slidingWindow)
            ?? container.decodeIfPresent(Int.self, forKey: .windowSize) ?? 2048
        slidingWindowPattern = try container.decodeIfPresent(Int.self, forKey: .slidingWindowPattern) ?? 8
        ropeScalingFactor = try container.decodeIfPresent(Float.self, forKey: .ropeScalingFactor)
        ropeInverseFrequencies = try container.decode(RoPEFrequencies.self, forKey: .ropeInverseFrequencies)
        tieWordEmbeddings = try container.decodeIfPresent(Bool.self, forKey: .tieWordEmbeddings) ?? true
        scaleEmbedding = try container.decodeIfPresent(Bool.self, forKey: .scaleEmbedding) ?? false
        guard ropeInverseFrequencies.full.count == headDim / 2,
              ropeInverseFrequencies.local.count == headDim / 2 else {
            throw DecodingError.dataCorruptedError(
                forKey: .ropeInverseFrequencies, in: container,
                debugDescription: "plamo_rope_inv_freq must have head_dim / 2 entries"
            )
        }
    }

    func isFullAttention(layer: Int) -> Bool {
        (layer + 1) % slidingWindowPattern == 0
    }
}

enum Plamo3Registration {
    static func register() async {
        await LLMTypeRegistry.shared.registerModelType("plamo3") { data in
            Plamo3Model(try JSONDecoder().decode(Plamo3Configuration.self, from: data))
        }
    }
}

private final class Plamo3RMSNorm: Module {
    let weight: MLXArray
    let eps: Float
    let offset: Float

    init(dimensions: Int, eps: Float, offset: Float = 1) {
        weight = MLXArray.zeros([dimensions])
        self.eps = eps
        self.offset = offset
        super.init()
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        let value = x.asType(.float32)
        let normalized = value * rsqrt(mean(value * value, axis: -1, keepDims: true) + eps)
        return normalized.asType(x.dtype) * (weight + offset)
    }
}

/// YaRN RoPE using the precomputed frequencies from config.json.
private struct Plamo3RoPE {
    let inverseFrequencies: MLXArray
    let concentration: Float

    init(configuration: Plamo3Configuration, fullAttention: Bool) {
        let values = fullAttention
            ? configuration.ropeInverseFrequencies.full
            : configuration.ropeInverseFrequencies.local
        inverseFrequencies = MLXArray(values)
        if fullAttention, let factor = configuration.ropeScalingFactor, factor != 1 {
            concentration = 1 + 0.1 * log(factor)
        } else {
            concentration = 1
        }
    }

    func callAsFunction(_ x: MLXArray, offset: Int) -> MLXArray {
        let positions = MLXArray(Int32(0) ..< Int32(x.dim(-2))).asType(.float32) + Float(offset)
        var phase = positions.expandedDimensions(axis: -1) * inverseFrequencies
        phase = concatenated([phase, phase], axis: -1)
        let cosine = cos(phase).asType(x.dtype) * concentration
        let sine = sin(phase).asType(x.dtype) * concentration
        let half = x.dim(-1) / 2
        let rotated = concatenated([-x[.ellipsis, half...], x[.ellipsis, ..<half]], axis: -1)
        return x * cosine + rotated * sine
    }
}

private final class Plamo3Attention: Module {
    let attentionHeads: Int
    let kvHeads: Int
    let headDim: Int
    let scale: Float
    let rope: Plamo3RoPE

    @ModuleInfo(key: "qkv_proj") var qkvProjection: Linear
    @ModuleInfo(key: "o_proj") var outputProjection: Linear
    @ModuleInfo(key: "q_norm") var queryNorm: Plamo3RMSNorm
    @ModuleInfo(key: "k_norm") var keyNorm: Plamo3RMSNorm

    init(_ configuration: Plamo3Configuration, layer: Int) {
        attentionHeads = configuration.attentionHeads
        kvHeads = configuration.kvHeads
        headDim = configuration.headDim
        scale = pow(Float(headDim), -0.5)
        rope = Plamo3RoPE(configuration: configuration, fullAttention: configuration.isFullAttention(layer: layer))
        let projectionSize = (attentionHeads + 2 * kvHeads) * headDim
        _qkvProjection.wrappedValue = Linear(configuration.hiddenSize, projectionSize, bias: false)
        _outputProjection.wrappedValue = Linear(attentionHeads * headDim, configuration.hiddenSize, bias: false)
        _queryNorm.wrappedValue = Plamo3RMSNorm(dimensions: headDim, eps: configuration.rmsNormEps)
        _keyNorm.wrappedValue = Plamo3RMSNorm(dimensions: headDim, eps: configuration.rmsNormEps)
        super.init()
    }

    func callAsFunction(
        _ x: MLXArray, mask: MLXFast.ScaledDotProductAttentionMaskMode, cache: KVCache?
    ) -> MLXArray {
        let (batch, length) = (x.dim(0), x.dim(1))
        // Quantized scales are FP16, so restore the activation dtype after each projection.
        let qkv = qkvProjection(x).asType(x.dtype)
        let queryEnd = attentionHeads * headDim
        let parts = qkv.split(indices: [queryEnd, queryEnd + kvHeads * headDim], axis: -1)
        var queries = parts[0].reshaped(batch, length, attentionHeads, headDim).transposed(0, 2, 1, 3)
        var keys = parts[1].reshaped(batch, length, kvHeads, headDim).transposed(0, 2, 1, 3)
        let values = parts[2].reshaped(batch, length, kvHeads, headDim).transposed(0, 2, 1, 3)

        queries = queryNorm(queries)
        keys = keyNorm(keys)
        let offset = cache?.offset ?? 0
        queries = rope(queries, offset: offset)
        keys = rope(keys, offset: offset)

        let output = attentionWithCacheUpdate(
            queries: queries, keys: keys, values: values, cache: cache, scale: scale, mask: mask
        )
        .transposed(0, 2, 1, 3)
        .reshaped(batch, length, attentionHeads * headDim)
        return outputProjection(output).asType(x.dtype)
    }
}

private final class Plamo3MLP: Module {
    @ModuleInfo(key: "gate_up_proj") var gateUpProjection: Linear
    @ModuleInfo(key: "down_proj") var downProjection: Linear

    init(_ configuration: Plamo3Configuration) {
        _gateUpProjection.wrappedValue = Linear(
            configuration.hiddenSize, configuration.intermediateSize * 2, bias: false
        )
        _downProjection.wrappedValue = Linear(configuration.intermediateSize, configuration.hiddenSize, bias: false)
        super.init()
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        let (gate, value) = gateUpProjection(x).asType(x.dtype).split(axis: -1)
        let gate32 = gate.asType(.float32)
        let activated = (gate32 * sigmoid(gate32)).asType(gate.dtype)
        return downProjection(activated * value).asType(x.dtype)
    }
}

private final class Plamo3DecoderLayer: Module {
    let fullAttention: Bool

    @ModuleInfo var mixer: Plamo3Attention
    @ModuleInfo var mlp: Plamo3MLP
    @ModuleInfo(key: "pre_mixer_norm") var preMixerNorm: Plamo3RMSNorm
    @ModuleInfo(key: "post_mixer_norm") var postMixerNorm: Plamo3RMSNorm
    @ModuleInfo(key: "pre_mlp_norm") var preMLPNorm: Plamo3RMSNorm
    @ModuleInfo(key: "post_mlp_norm") var postMLPNorm: Plamo3RMSNorm

    init(_ configuration: Plamo3Configuration, layer: Int) {
        fullAttention = configuration.isFullAttention(layer: layer)
        let eps = configuration.rmsNormEps
        let size = configuration.hiddenSize
        _mixer.wrappedValue = Plamo3Attention(configuration, layer: layer)
        _mlp.wrappedValue = Plamo3MLP(configuration)
        _preMixerNorm.wrappedValue = Plamo3RMSNorm(dimensions: size, eps: eps)
        _postMixerNorm.wrappedValue = Plamo3RMSNorm(dimensions: size, eps: eps, offset: 1.0 / 5)
        _preMLPNorm.wrappedValue = Plamo3RMSNorm(dimensions: size, eps: eps)
        _postMLPNorm.wrappedValue = Plamo3RMSNorm(dimensions: size, eps: eps, offset: Float(1.0 / pow(5.0, 1.5)))
        super.init()
    }

    func callAsFunction(
        _ x: MLXArray, mask: MLXFast.ScaledDotProductAttentionMaskMode, cache: KVCache?
    ) -> MLXArray {
        let attended = x + postMixerNorm(mixer(preMixerNorm(x), mask: mask, cache: cache))
        return attended + postMLPNorm(mlp(preMLPNorm(attended)))
    }
}

private final class Plamo3Decoder: Module {
    let windowSize: Int
    let fullIndex: Int
    let slidingIndex: Int?

    @ModuleInfo var layers: [Plamo3DecoderLayer]

    init(_ configuration: Plamo3Configuration) {
        windowSize = configuration.windowSize
        let layers = (0 ..< configuration.hiddenLayers).map { Plamo3DecoderLayer(configuration, layer: $0) }
        fullIndex = layers.firstIndex { $0.fullAttention } ?? 0
        slidingIndex = layers.firstIndex { !$0.fullAttention }
        _layers.wrappedValue = layers
        super.init()
    }

    func callAsFunction(_ x: MLXArray, cache: [KVCache]?) -> MLXArray {
        let fullMask = createAttentionMask(h: x, cache: cache?[fullIndex])
        let slidingMask: MLXFast.ScaledDotProductAttentionMaskMode = slidingIndex.map {
            createAttentionMask(h: x, cache: cache?[$0], windowSize: windowSize)
        } ?? .none
        var h = x
        for (index, layer) in layers.enumerated() {
            h = layer(h, mask: layer.fullAttention ? fullMask : slidingMask, cache: cache?[index])
        }
        return h
    }
}

private final class Plamo3Inner: Module {
    let configuration: Plamo3Configuration

    @ModuleInfo(key: "embed_tokens") var embedTokens: Embedding
    @ModuleInfo var layers: Plamo3Decoder
    @ModuleInfo var norm: Plamo3RMSNorm

    init(_ configuration: Plamo3Configuration) {
        self.configuration = configuration
        _embedTokens.wrappedValue = Embedding(
            embeddingCount: configuration.vocabularySize, dimensions: configuration.hiddenSize
        )
        _layers.wrappedValue = Plamo3Decoder(configuration)
        _norm.wrappedValue = Plamo3RMSNorm(dimensions: configuration.hiddenSize, eps: configuration.rmsNormEps)
        super.init()
    }

    func callAsFunction(_ inputs: MLXArray, cache: [KVCache]?) -> MLXArray {
        var h = embedTokens(inputs)
        if configuration.scaleEmbedding {
            h = h * sqrt(Float(configuration.hiddenSize))
        }
        return norm(layers(h, cache: cache))
    }
}

final class Plamo3Model: Module, LLMModel {
    private let configuration: Plamo3Configuration

    @ModuleInfo fileprivate var model: Plamo3Inner
    @ModuleInfo(key: "lm_head") var lmHead: Linear?

    var vocabularySize: Int { configuration.vocabularySize }

    init(_ configuration: Plamo3Configuration) {
        self.configuration = configuration
        _model.wrappedValue = Plamo3Inner(configuration)
        if !configuration.tieWordEmbeddings {
            _lmHead.wrappedValue = Linear(configuration.hiddenSize, configuration.vocabularySize, bias: false)
        }
        super.init()
    }

    func callAsFunction(_ inputs: MLXArray, cache: [KVCache]?) -> MLXArray {
        let output = model(inputs, cache: cache)
        if let lmHead {
            return lmHead(output).asType(.float32)
        }
        return model.embedTokens.asLinear(output).asType(.float32)
    }

    func sanitize(weights: [String: MLXArray]) -> [String: MLXArray] {
        guard configuration.tieWordEmbeddings else { return weights }
        return weights.filter { !$0.key.hasPrefix("lm_head.") }
    }

    func newCache(parameters: GenerateParameters?) throws -> [KVCache] {
        try model.layers.layers.map { layer in
            layer.fullAttention
                ? try makeAttentionKVCache(parameters: parameters)
                : try makeSlidingWindowKVCache(parameters: parameters, window: configuration.windowSize)
        }
    }

    var loraLayers: [Module] { model.layers.layers }
}
#endif
