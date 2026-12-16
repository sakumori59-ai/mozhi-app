import Foundation
import llama

/// Generation parameters, mirrored from the PC final configuration
/// (round 33): temp 0.7, rep_pen 1.05, amount_gen 448, broad3 stops.
/// Context is 8192 on the phone (PC uses 12288; the 4B model at
/// 8192 keeps KV cache small enough for the iOS per-app memory cap).
struct GenerationParams {
    var temperature: Float = 0.7
    var topP: Float = 0.95
    var minP: Float = 0.05
    var repeatPenalty: Float = 1.05
    var repeatLastN: Int = 1024
    var maxTokens: Int = 448
    var contextSize: Int = 8192
    var stopStrings: [String] = ["（", "(", "我……一直", "我一直在", "我都在", "求你", "\n\n"]
    var seed: UInt32 = 0   // 0 = random

    /// Retry escalation (PC proxy v2.6): bigger budget, new seed.
    func escalated(level: Int) -> GenerationParams {
        var copy = self
        copy.maxTokens = level == 1 ? 512 : 640
        copy.seed = UInt32.random(in: 1...UInt32.max)
        return copy
    }
}

enum EngineError: LocalizedError {
    case modelNotInstalled
    case modelLoadFailed(String)
    case generationFailed(String)

    var errorDescription: String? {
        switch self {
        case .modelNotInstalled:
            return "模型还没装好。在设置里导入 GGUF 模型文件（电脑下好传到手机，再选文件导入）。"
        case .modelLoadFailed(let detail):
            return "模型加载失败：\(detail)"
        case .generationFailed(let detail):
            return "生成失败：\(detail)"
        }
    }
}

/// The inference boundary. LlamaEngine is the real implementation;
/// StubEngine is the no-model fallback so the UI still runs before
/// a GGUF file is imported.
protocol ChatEngine: AnyObject {
    var isModelLoaded: Bool { get }
    func loadModelIfNeeded() async throws
    /// Streams raw model output (think block included). Callers run
    /// ThinkFilter on the accumulated text; the UI only ever shows
    /// the post-think spoken part (hidden-thinking presentation).
    func generate(prompt: String, params: GenerationParams) -> AsyncThrowingStream<String, Error>
    /// Ask an in-flight generation to stop at the next token.
    func cancelGeneration()
}

extension ChatEngine {
    func cancelGeneration() {}
}

/// Placeholder engine used when no model file is imported yet.
/// Returns a canned think+speech sample so the full pipeline
/// (prompt build, think filtering, retry, rendering) runs.
final class StubEngine: ChatEngine {
    private(set) var isModelLoaded = false

    func loadModelIfNeeded() async throws {
        isModelLoaded = true
    }

    func generate(prompt: String, params: GenerationParams) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let sample = "他来了。先接住他，慢慢说。</think>来了？坐一会儿，我在呢。"
            let chunks = stride(from: 0, to: sample.count, by: 4).map { start -> String in
                let from = sample.index(sample.startIndex, offsetBy: start)
                let to = sample.index(from, offsetBy: min(4, sample.count - start))
                return String(sample[from..<to])
            }
            Task {
                for chunk in chunks {
                    try? await Task.sleep(nanoseconds: 30_000_000)
                    continuation.yield(chunk)
                }
                continuation.finish()
            }
        }
    }
}

// MARK: - Real llama.cpp engine

/// llama.cpp-backed engine (docs/llama-integration-plan.md §3).
///
/// Robustness choices across llama.cpp releases:
/// - Only the stable core C API is used (model load, context init,
///   tokenize, decode, logits, token-to-piece, EOG check).
/// - Sampling (repeat penalty -> temperature -> min-p -> top-p)
///   runs in Swift over raw logits instead of the sampler-chain
///   API, whose signatures drift between releases.
/// - All llama calls run on one serial queue; the context is
///   created once and its memory cleared before each generation.
/// - The model file comes from ModelStore (Documents/*.gguf,
///   imported by hand; the app never downloads a model itself).
final class LlamaEngine: ChatEngine {
    private let queue = DispatchQueue(label: "com.mozhi.llama", qos: .userInitiated)
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var vocab: OpaquePointer?
    private var loadedModelPath: String?
    private let cancelLock = NSLock()
    private var cancelled = false

    private(set) var isModelLoaded = false

    deinit {
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
    }

    func cancelGeneration() {
        cancelLock.lock()
        cancelled = true
        cancelLock.unlock()
    }

    private var isCancelled: Bool {
        cancelLock.lock()
        defer { cancelLock.unlock() }
        return cancelled
    }

    private func resetCancel() {
        cancelLock.lock()
        cancelled = false
        cancelLock.unlock()
    }

    func loadModelIfNeeded() async throws {
        guard let url = await ModelStore.shared.currentModelURL else {
            throw EngineError.modelNotInstalled
        }
        if isModelLoaded, loadedModelPath == url.path {
            return
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    try loadModel(at: url)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// Runs on `queue`.
    private func loadModel(at url: URL) throws {
        llama_backend_init()

        if let context { llama_free(context); self.context = nil }
        if let model { llama_model_free(model); self.model = nil }
        isModelLoaded = false

        var modelParams = llama_model_default_params()
        modelParams.n_gpu_layers = 999   // full Metal offload
        guard let loaded = llama_model_load_from_file(url.path, modelParams) else {
            throw EngineError.modelLoadFailed("模型文件读不进来（文件损坏或不是 GGUF？）")
        }
        model = loaded
        vocab = llama_model_get_vocab(loaded)

        var ctxParams = llama_context_default_params()
        ctxParams.n_ctx = 8192
        ctxParams.n_batch = 512
        ctxParams.type_k = GGML_TYPE_Q8_0
        ctxParams.type_v = GGML_TYPE_Q8_0
        guard let ctx = llama_init_from_model(loaded, ctxParams) else {
            llama_model_free(loaded)
            model = nil
            vocab = nil
            throw EngineError.modelLoadFailed("上下文建不起来（内存不够？）")
        }
        context = ctx
        loadedModelPath = url.path
        isModelLoaded = true
    }

    func generate(prompt: String, params: GenerationParams) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            continuation.onTermination = { [weak self] _ in
                self?.cancelGeneration()
            }
            queue.async { [self] in
                resetCancel()
                do {
                    try runGeneration(prompt: prompt, params: params, continuation: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// Runs on `queue`. Prefills in n_batch chunks, then samples
    /// token by token, yielding decoded UTF-8 increments.
    private func runGeneration(prompt: String,
                               params: GenerationParams,
                               continuation: AsyncThrowingStream<String, Error>.Continuation) throws {
        guard model != nil, let context, let vocab else {
            throw EngineError.modelNotInstalled
        }

        llama_memory_clear(llama_get_memory(context), true)

        let promptTokens = try tokenize(prompt)
        guard !promptTokens.isEmpty else {
            throw EngineError.generationFailed("提示词 tokenize 为空")
        }

        let batchSize = 512
        var offset = 0
        while offset < promptTokens.count {
            if isCancelled { return }
            let end = min(offset + batchSize, promptTokens.count)
            var chunk = Array(promptTokens[offset..<end])
            let rc = chunk.withUnsafeMutableBufferPointer { buf -> Int32 in
                let batch = llama_batch_get_one(buf.baseAddress, Int32(buf.count))
                return llama_decode(context, batch)
            }
            guard rc == 0 else {
                throw EngineError.generationFailed("prefill 失败（code \(rc)）")
            }
            offset = end
        }

        var rng = SplitMix64(seed: params.seed == 0
                               ? UInt64.random(in: UInt64.min...UInt64.max)
                               : UInt64(params.seed))
        var historyTokens = promptTokens
        var pendingBytes: [UInt8] = []
        var emittedText = ""
        var yieldedCount = 0
        // PC proxy v2.6 removes "\n\n" from the stop list so the
        // think block is never cut mid-paragraph; sentence closing
        // is ThinkFilter's job.
        let effectiveStops = params.stopStrings.filter { $0 != "\n\n" }

        for _ in 0..<params.maxTokens {
            if isCancelled { return }
            guard let logitsPtr = llama_get_logits_ith(context, -1) else {
                throw EngineError.generationFailed("拿不到 logits")
            }
            let nVocab = Int(llama_vocab_n_tokens(vocab))
            let logits = Array(UnsafeBufferPointer(start: logitsPtr, count: nVocab))
            let token = sample(logits: logits, history: historyTokens, params: params, rng: &rng)
            if llama_vocab_is_eog(vocab, token) { break }
            historyTokens.append(token)

            pendingBytes.append(contentsOf: pieceBytes(for: token))
            let (decoded, consumed) = decodeUTF8Prefix(pendingBytes)
            if consumed > 0 {
                pendingBytes.removeFirst(consumed)
                emittedText += decoded
                if let cut = stopCut(in: emittedText, stopStrings: effectiveStops) {
                    let keep = String(emittedText[..<cut])
                    if keep.count > yieldedCount {
                        continuation.yield(String(keep.dropFirst(yieldedCount)))
                    }
                    return
                }
                continuation.yield(decoded)
                yieldedCount += decoded.count
            }

            var next = [token]
            let rc = next.withUnsafeMutableBufferPointer { buf -> Int32 in
                let batch = llama_batch_get_one(buf.baseAddress, 1)
                return llama_decode(context, batch)
            }
            guard rc == 0 else {
                throw EngineError.generationFailed("decode 失败（code \(rc)）")
            }
        }
    }

    private func tokenize(_ text: String) throws -> [llama_token] {
        guard let vocab else { throw EngineError.modelNotInstalled }
        let utf8 = Array(text.utf8)
        var capacity = utf8.count + 16
        for _ in 0..<2 {
            var tokens = [llama_token](repeating: 0, count: capacity)
            let count = tokens.withUnsafeMutableBufferPointer { buf -> Int32 in
                utf8.withUnsafeBufferPointer { textBuf -> Int32 in
                    guard let base = textBuf.baseAddress else { return -1 }
                    return base.withMemoryRebound(to: CChar.self, capacity: utf8.count) { cBase in
                        llama_tokenize(vocab, cBase, Int32(utf8.count),
                                       buf.baseAddress, Int32(capacity),
                                       false, true)
                    }
                }
            }
            if count >= 0 {
                return Array(tokens.prefix(Int(count)))
            }
            capacity = Int(-count)
        }
        throw EngineError.generationFailed("tokenize 失败")
    }

    private func pieceBytes(for token: llama_token) -> [UInt8] {
        guard let vocab else { return [] }
        var buffer = [CChar](repeating: 0, count: 256)
        let written = buffer.withUnsafeMutableBufferPointer { buf -> Int32 in
            llama_token_to_piece(vocab, token, buf.baseAddress, Int32(buf.count), 0, true)
        }
        guard written > 0 else { return [] }
        return buffer.prefix(Int(written)).map { UInt8(bitPattern: $0) }
    }

    /// Longest valid UTF-8 prefix; (string, bytes consumed).
    private func decodeUTF8Prefix(_ bytes: [UInt8]) -> (String, Int) {
        guard !bytes.isEmpty else { return ("", 0) }
        var end = bytes.count
        while end > 0 {
            if let s = String(bytes: Array(bytes[..<end]), encoding: .utf8) {
                return (s, end)
            }
            end -= 1
            if bytes.count - end > 3 { break }
        }
        return ("", 0)
    }

    private func stopCut(in text: String, stopStrings: [String]) -> String.Index? {
        var earliest: String.Index?
        for stop in stopStrings where !stop.isEmpty {
            if let range = text.range(of: stop) {
                if earliest == nil || range.lowerBound < earliest! {
                    earliest = range.lowerBound
                }
            }
        }
        return earliest
    }

    /// Repeat penalty -> temperature -> min-p -> top-p -> sample.
    private func sample(logits: [Float],
                        history: [llama_token],
                        params: GenerationParams,
                        rng: inout SplitMix64) -> llama_token {
        var adjusted = logits

        if params.repeatPenalty != 1.0 {
            var seen = Set<llama_token>()
            for token in history.suffix(params.repeatLastN) { seen.insert(token) }
            for token in seen {
                let idx = Int(token)
                guard idx >= 0, idx < adjusted.count else { continue }
                adjusted[idx] = adjusted[idx] > 0
                    ? adjusted[idx] / params.repeatPenalty
                    : adjusted[idx] * params.repeatPenalty
            }
        }

        let temperature = max(params.temperature, 0.01)
        let maxLogit = adjusted.max() ?? 0
        var probs = adjusted.map { exp(($0 - maxLogit) / temperature) }
        let sum = probs.reduce(0, +)
        guard sum > 0 else { return 0 }
        for i in probs.indices { probs[i] /= sum }

        let topProb = probs.max() ?? 0
        let minThreshold = params.minP * topProb
        var candidates: [(token: llama_token, prob: Float)] = []
        candidates.reserveCapacity(256)
        for (idx, p) in probs.enumerated() where p >= minThreshold && p > 0 {
            candidates.append((llama_token(idx), p))
        }
        if candidates.isEmpty {
            let best = probs.enumerated().max(by: { $0.element < $1.element })?.offset ?? 0
            return llama_token(best)
        }

        candidates.sort { $0.prob > $1.prob }
        var kept: [(token: llama_token, prob: Float)] = []
        var cumulative: Float = 0
        for candidate in candidates {
            kept.append(candidate)
            cumulative += candidate.prob
            if cumulative >= params.topP { break }
        }
        let keptSum = kept.reduce(Float(0)) { $0 + $1.prob }
        var draw = Float(rng.nextUnit()) * keptSum
        for candidate in kept {
            draw -= candidate.prob
            if draw <= 0 { return candidate.token }
        }
        return kept[kept.count - 1].token
    }
}

/// Small deterministic RNG for sampling (seeded per generation).
struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func nextUnit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }
}
