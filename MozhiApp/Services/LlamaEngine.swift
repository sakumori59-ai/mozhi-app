import Foundation
import CryptoKit
import llama

/// Speed tier (Settings > 反应速度). Fast prefers a Q4 model file
/// when several are imported and caps bubble reactions at 60
/// tokens; balanced keeps the selected model and allows 120.
/// Chat replies keep the round-33 budget in both tiers.
enum SpeedTier: String, CaseIterable {
    case fast
    case balanced

    static let defaultsKey = "speedTier"

    static var current: SpeedTier {
        SpeedTier(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .fast
    }

    var reactionMaxTokens: Int {
        switch self {
        case .fast: return 60
        case .balanced: return 120
        }
    }

    var label: String {
        switch self {
        case .fast: return "快"
        case .balanced: return "均衡"
        }
    }
}

/// One generation's measured timings (speed layer). Written by
/// the engine after every generation and read by Settings >
/// 速度实测. Values are always measured on device, never seeded.
struct SpeedMetrics: Codable, Equatable {
    var mode: String            // "聊天" / "气泡反应"
    var prefillMs: Double       // cache restore + tail prefill
    var firstTokenMs: Double    // internal: first raw token yielded
    /// First token the user can actually see (0.3.5):
    /// generation start -> first non-empty visible
    /// spoken text. Settings displays this figure;
    /// `firstTokenMs` stays as the internal raw-token
    /// timing. Nil on metrics recorded before 0.3.5.
    var firstVisibleTokenMs: Double? = nil
    var tokensPerSecond: Double
    var promptTokens: Int
    var generatedTokens: Int
    var prefixCacheHit: Bool
    var recordedAt: Date
    /// True when generation stopped at the token budget
    /// instead of end-of-generation (0.4.1): ChatStore
    /// keeps the partial reply and marks it 未说完.
    /// Nil on metrics recorded before 0.4.1.
    var truncated: Bool? = nil

    private static let defaultsKey = "speedMetrics.last"

    func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(self) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    static func load() -> SpeedMetrics? {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SpeedMetrics.self, from: data)
    }
}

/// Cold vs cached first-token timings (0.2.9 speed layer),
/// measured on device across launches: the first generation
/// after process start with a prefix-cache miss is the cold
/// figure; the latest cache-hit generation is the cached
/// figure. Warmup time (model load + prefix restore/prefill
/// at launch) is recorded separately. Nothing is seeded.
struct SpeedBenchmark: Codable, Equatable {
    var coldFirstTokenMs: Double?
    var cachedFirstTokenMs: Double?
    var warmupMs: Double?
    var warmupCacheHit: Bool?
    var recordedAt: Date = Date()

    private static let defaultsKey = "speedBenchmark.last"

    func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(self) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    static func load() -> SpeedBenchmark? {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SpeedBenchmark.self, from: data)
    }
}

/// Generation parameters, mirrored from the PC final configuration
/// (round 33): temp 0.7, amount_gen 448, broad3 stops. Repeat
/// penalty is 1.08 on the phone (0.2.9 micro-tuning against the
/// 4B model's short-reply loops; PC 9B keeps 1.05). Context is
/// 8192 on the phone (PC uses 12288; the 4B model at 8192 keeps
/// KV cache small enough for the iOS per-app memory cap).
struct GenerationParams {
    var temperature: Float = 0.7
    var topP: Float = 0.95
    var minP: Float = 0.05
    var repeatPenalty: Float = 1.08
    var repeatLastN: Int = 1024
    var maxTokens: Int = 448
    var contextSize: Int = 8192
    var stopStrings: [String] = ["（", "(", "我……一直", "我一直在", "我都在", "求你", "\n\n"]
    var seed: UInt32 = 0   // 0 = random
    var isReaction = false

    /// Retry escalation (PC proxy v2.6): bigger budget, new seed.
    func escalated(level: Int) -> GenerationParams {
        var copy = self
        copy.maxTokens = level == 1 ? 512 : 640
        copy.seed = UInt32.random(in: 1...UInt32.max)
        return copy
    }

    /// Short-input turns (0.3.1): the strong prefill closes
    /// think and opens with the catching lead, so a short
    /// budget is plenty and the turn stays fast. First
    /// attempt temp 0.7; the single allowed retry runs
    /// hotter with a fresh seed and a rotated lead.
    func shortInputFirst() -> GenerationParams {
        var copy = self
        copy.maxTokens = 160
        return copy
    }

    func shortInputRetry() -> GenerationParams {
        var copy = self
        copy.temperature = 0.9
        copy.repeatPenalty = 1.15
        copy.maxTokens = 160
        copy.seed = UInt32.random(in: 1...UInt32.max)
        return copy
    }

    /// Non-anchor short inputs (0.3.2): the strong prefill
    /// opens with a contentful lead and the model
    /// continues with concrete talk, so the budget is a
    /// little larger than the anchor turns' 160 — 200
    /// tokens leaves room for a real follow-up sentence
    /// or two without paying the full 448. The single
    /// retry runs hotter with a fresh seed and the next
    /// rotated lead.
    func shortReplyFirst() -> GenerationParams {
        var copy = self
        copy.maxTokens = 200
        return copy
    }

    func shortReplyRetry() -> GenerationParams {
        var copy = self
        copy.temperature = 0.9
        copy.repeatPenalty = 1.15
        copy.maxTokens = 200
        copy.seed = UInt32.random(in: 1...UInt32.max)
        return copy
    }

    /// Dedupe retry (PC proxy v2.7): temp 0.9, repeat penalty
    /// 1.15, fresh seed — force a different opening.
    func dedupeRetry() -> GenerationParams {
        var copy = self
        copy.temperature = 0.9
        copy.repeatPenalty = 1.15
        copy.seed = UInt32.random(in: 1...UInt32.max)
        return copy
    }

    /// Structured-think point fill (0.4.0): one short
    /// phrase, cool sampling, stop at the first line
    /// break or period. 24 tokens at Q6 speed is about
    /// a second — the checklist's whole latency budget;
    /// the static prefix is shared with the reply
    /// prompt, so prefill is tail-only.
    func checklistFill() -> GenerationParams {
        var copy = self
        copy.temperature = 0.3
        copy.maxTokens = 24
        copy.stopStrings = ["\n", "。", "<|im_end|>"]
        return copy
    }

    /// Co-browsing bubble reaction: short cap, same sampling.
    static func reaction(tier: SpeedTier) -> GenerationParams {
        var params = GenerationParams()
        params.maxTokens = tier.reactionMaxTokens
        params.isReaction = true
        return params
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
    /// Split-prompt generation: the engine may serve the static
    /// prefix from its KV cache and prefill only the tail.
    func generate(parts: PromptBuilder.PromptParts, params: GenerationParams) -> AsyncThrowingStream<String, Error>
    /// Ask an in-flight generation to stop at the next token.
    func cancelGeneration()
    /// Timings of the most recent generation (nil before the first).
    var lastMetrics: SpeedMetrics? { get }
    /// Launch warmup: load the model and restore/prefill the
    /// static prefix KV cache so the first real reply skips
    /// the cold path. No-op for engines without a cache.
    func warmup(staticPrefix: String) async
}

extension ChatEngine {
    func cancelGeneration() {}
    var lastMetrics: SpeedMetrics? { nil }
    func warmup(staticPrefix: String) async {}
    func generate(parts: PromptBuilder.PromptParts, params: GenerationParams) -> AsyncThrowingStream<String, Error> {
        generate(prompt: parts.full, params: params)
    }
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
    private(set) var lastMetrics: SpeedMetrics?
    /// True once any generation ran in this process; the
    /// first cache-miss generation is the cold benchmark.
    private var hasGeneratedThisProcess = false

    /// Prefix KV cache (speed layer): the static prompt prefix
    /// (system + examples) is prefilled once; its seq-0 state is
    /// kept in memory and mirrored to Documents/Cache so a cold
    /// start skips the big prefill too. Keyed by SHA-256 of
    /// model path + prefix text, so a memory-pack change (which
    /// changes the prefix text) rebuilds automatically.
    private struct PrefixCache {
        let key: String
        let tokens: [llama_token]
        let stateData: Data
    }
    private var prefixCache: PrefixCache?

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
        // Fast tier prefers a Q4 file when several models are
        // imported (Q4 decodes faster than Q6; the Settings copy
        // labels the ~30% figure as an estimate until measured).
        let url: URL?
        if SpeedTier.current == .fast,
           let q4 = await ModelStore.shared.models.first(where: {
               $0.name.uppercased().contains("Q4")
           }) {
            url = q4.url
        } else {
            url = await ModelStore.shared.currentModelURL
        }
        guard let url else {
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

    /// Launch warmup (0.2.9): load the model, then restore the
    /// static prefix KV state from disk (or prefill and cache
    /// it) before iuL sends anything, so his first message
    /// pays only the tail prefill. Records the measured
    /// warmup time for Settings > 速度实测. Failures are
    /// swallowed — warmup is an optimization, never a gate.
    func warmup(staticPrefix: String) async {
        do {
            try await loadModelIfNeeded()
        } catch {
            return
        }
        guard !staticPrefix.isEmpty else { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                defer { cont.resume() }
                guard let context else { return }
                // 0.3.4: if a real generation already ran
                // this process, it built/restored the
                // prefix cache itself — warmup has nothing
                // left to do. The timer starts here, inside
                // the queue, so queue wait behind iuL's own
                // messages is never billed as warmup time
                // (the 268 s figure on 2026-12-17 was
                // mostly queue wait plus first-load cost,
                // not prefix work). Warmup does exactly:
                // restore the state file when it validates,
                // otherwise one prefix prefill + store.
                guard !hasGeneratedThisProcess else { return }
                let start = DispatchTime.now().uptimeNanoseconds
                do {
                    let tokens = try tokenize(staticPrefix)
                    guard !tokens.isEmpty else { return }
                    llama_memory_clear(llama_get_memory(context), true)
                    let key = prefixCacheKey(prefixText: staticPrefix)
                    let hit = restorePrefixState(key: key, expectedTokens: tokens)
                    if !hit {
                        try prefill(tokens: tokens)
                        storePrefixState(key: key, tokens: tokens)
                    }
                    let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                    var benchmark = SpeedBenchmark.load() ?? SpeedBenchmark()
                    benchmark.warmupMs = ms
                    benchmark.warmupCacheHit = hit
                    benchmark.recordedAt = Date()
                    benchmark.save()
                } catch {
                    // Warmup is best-effort; the first real
                    // generation rebuilds whatever is missing.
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
        prefixCache = nil
        isModelLoaded = true
    }

    func generate(prompt: String, params: GenerationParams) -> AsyncThrowingStream<String, Error> {
        generate(parts: PromptBuilder.PromptParts(staticPrefix: "", dynamicTail: prompt),
                 params: params)
    }

    func generate(parts: PromptBuilder.PromptParts, params: GenerationParams) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            continuation.onTermination = { [weak self] _ in
                self?.cancelGeneration()
            }
            queue.async { [self] in
                resetCancel()
                do {
                    try runGeneration(parts: parts, params: params, continuation: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// Runs on `queue`. Serves the static prefix from the KV
    /// cache when possible, prefills the tail in n_batch chunks,
    /// then samples token by token, yielding decoded UTF-8
    /// increments. Every exit path leaves the context in a state
    /// the next generation fully resets (memory clear + prefix
    /// restore), so cancelling mid-generation never poisons the
    /// next turn.
    private func runGeneration(parts: PromptBuilder.PromptParts,
                               params: GenerationParams,
                               continuation: AsyncThrowingStream<String, Error>.Continuation) throws {
        guard model != nil, let context, let vocab else {
            throw EngineError.modelNotInstalled
        }
        let generationStart = DispatchTime.now().uptimeNanoseconds

        let prefixTokens = parts.staticPrefix.isEmpty ? [] : try tokenize(parts.staticPrefix)
        let tailTokens = try tokenize(parts.dynamicTail)
        guard !prefixTokens.isEmpty || !tailTokens.isEmpty else {
            throw EngineError.generationFailed("提示词 tokenize 为空")
        }

        // Prefill: restore the cached prefix state when the key
        // matches; otherwise prefill the prefix and cache it.
        // Any cache failure falls back to a plain full prefill.
        var cacheHit = false
        llama_memory_clear(llama_get_memory(context), true)
        if !prefixTokens.isEmpty {
            let key = prefixCacheKey(prefixText: parts.staticPrefix)
            if restorePrefixState(key: key, expectedTokens: prefixTokens) {
                cacheHit = true
            } else {
                try prefill(tokens: prefixTokens)
                storePrefixState(key: key, tokens: prefixTokens)
            }
        }
        try prefill(tokens: tailTokens)
        let prefillMs = Double(DispatchTime.now().uptimeNanoseconds - generationStart) / 1_000_000

        let promptTokens = prefixTokens + tailTokens
        var rng = SplitMix64(seed: params.seed == 0
                               ? UInt64.random(in: UInt64.min...UInt64.max)
                               : UInt64(params.seed))
        var historyTokens = promptTokens
        var pendingBytes: [UInt8] = []
        var emittedText = ""
        var yieldedCount = 0
        var generatedTokens = 0
        var firstTokenMs: Double?
        var firstVisibleTokenMs: Double?
        // Whether the prompt left the think block open
        // (no anchor mode does since 0.3.5; measured
        // anyway so the visible-token timing stays
        // honest for any prompt shape).
        let lastThinkOpen = parts.dynamicTail.range(of: "<think>", options: .backwards)
        let lastThinkClose = parts.dynamicTail.range(of: "</think>", options: .backwards)
        let startsInsideThink = lastThinkOpen != nil
            && (lastThinkClose == nil
                || lastThinkOpen!.lowerBound > lastThinkClose!.lowerBound)
        func markVisible(from text: String) {
            guard firstVisibleTokenMs == nil,
                  !ThinkFilter.visibleText(from: text,
                                           startsInsideThink: startsInsideThink).isEmpty
            else { return }
            firstVisibleTokenMs = Double(DispatchTime.now().uptimeNanoseconds - generationStart) / 1_000_000
        }
        var decodeStart: UInt64?
        // PC proxy v2.6 removes "\n\n" from the stop list so the
        // think block is never cut mid-paragraph; sentence closing
        // is ThinkFilter's job.
        let effectiveStops = params.stopStrings.filter { $0 != "\n\n" }

        func finishMetrics(truncated: Bool = false) {
            let now = DispatchTime.now().uptimeNanoseconds
            let decodeSeconds = decodeStart.map { Double(now - $0) / 1_000_000_000 } ?? 0
            let metrics = SpeedMetrics(
                mode: params.isReaction ? "气泡反应" : "聊天",
                prefillMs: prefillMs,
                firstTokenMs: firstTokenMs ?? Double(now - generationStart) / 1_000_000,
                firstVisibleTokenMs: firstVisibleTokenMs,
                tokensPerSecond: decodeSeconds > 0 ? Double(generatedTokens) / decodeSeconds : 0,
                promptTokens: promptTokens.count,
                generatedTokens: generatedTokens,
                prefixCacheHit: cacheHit,
                recordedAt: Date(),
                truncated: truncated)
            lastMetrics = metrics
            metrics.save()
            // Cold/cached benchmark tracks the first
            // visible token (what iuL perceives); the
            // raw first-token timing stays internal.
            let visibleMs = metrics.firstVisibleTokenMs ?? metrics.firstTokenMs
            var benchmark = SpeedBenchmark.load() ?? SpeedBenchmark()
            if cacheHit {
                benchmark.cachedFirstTokenMs = visibleMs
            } else if !hasGeneratedThisProcess {
                benchmark.coldFirstTokenMs = visibleMs
            }
            benchmark.recordedAt = Date()
            benchmark.save()
            hasGeneratedThisProcess = true
        }

        // Budget exit (0.4.1): the loop ends without EOG
        // or a stop string only when maxTokens ran out —
        // the reply is truncated and ChatStore keeps the
        // partial text instead of losing it.
        var hitBudget = true
        for _ in 0..<params.maxTokens {
            if isCancelled { finishMetrics(); return }
            guard let logitsPtr = llama_get_logits_ith(context, -1) else {
                throw EngineError.generationFailed("拿不到 logits")
            }
            let nVocab = Int(llama_vocab_n_tokens(vocab))
            let logits = Array(UnsafeBufferPointer(start: logitsPtr, count: nVocab))
            let token = sample(logits: logits, history: historyTokens, params: params, rng: &rng)
            if llama_vocab_is_eog(vocab, token) { hitBudget = false; break }
            historyTokens.append(token)
            generatedTokens += 1
            if decodeStart == nil { decodeStart = DispatchTime.now().uptimeNanoseconds }

            pendingBytes.append(contentsOf: pieceBytes(for: token))
            let (decoded, consumed) = decodeUTF8Prefix(pendingBytes)
            if consumed > 0 {
                pendingBytes.removeFirst(consumed)
                emittedText += decoded
                if let cut = stopCut(in: emittedText, stopStrings: effectiveStops) {
                    let keep = String(emittedText[..<cut])
                    if keep.count > yieldedCount {
                        continuation.yield(String(keep.dropFirst(yieldedCount)))
                        if firstTokenMs == nil {
                            firstTokenMs = Double(DispatchTime.now().uptimeNanoseconds - generationStart) / 1_000_000
                        }
                        markVisible(from: keep)
                    }
                    finishMetrics()
                    return
                }
                continuation.yield(decoded)
                if firstTokenMs == nil {
                    firstTokenMs = Double(DispatchTime.now().uptimeNanoseconds - generationStart) / 1_000_000
                }
                markVisible(from: emittedText)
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
        finishMetrics(truncated: hitBudget)
    }

    /// Prefills tokens in n_batch chunks. Runs on `queue`.
    private func prefill(tokens: [llama_token]) throws {
        guard let context else { throw EngineError.modelNotInstalled }
        let batchSize = 512
        var offset = 0
        while offset < tokens.count {
            if isCancelled { return }
            let end = min(offset + batchSize, tokens.count)
            var chunk = Array(tokens[offset..<end])
            let rc = chunk.withUnsafeMutableBufferPointer { buf -> Int32 in
                let batch = llama_batch_get_one(buf.baseAddress, Int32(buf.count))
                return llama_decode(context, batch)
            }
            guard rc == 0 else {
                throw EngineError.generationFailed("prefill 失败（code \(rc)）")
            }
            offset = end
        }
    }

    // MARK: - Prefix KV cache

    private func prefixCacheKey(prefixText: String) -> String {
        let material = (loadedModelPath ?? "") + "\n" + prefixText
        let digest = SHA256.hash(data: Data(material.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func prefixCacheFileURL(key: String) -> URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = documents.appendingPathComponent("Cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("prefix-\(key.prefix(16)).bin")
    }

    /// Restores the cached seq-0 state for `key`. Tries memory
    /// first, then the state file. Returns false (caller then
    /// prefills) on any mismatch or failure.
    private func restorePrefixState(key: String, expectedTokens: [llama_token]) -> Bool {
        guard let context else { return false }
        if let prefixCache, prefixCache.key == key,
           prefixCache.tokens == expectedTokens {
            return setStateData(prefixCache.stateData)
        }
        // Cold start: load the state file, verify its token list
        // matches the prefix we just tokenized, then keep the
        // state bytes in memory for later turns.
        let url = prefixCacheFileURL(key: key)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        var loadedTokens = [llama_token](repeating: 0, count: expectedTokens.count)
        var loadedCount: Int = 0
        // Release header: returns size_t (positive = ok, zero =
        // failed), not Bool.
        let loadedBytes = loadedTokens.withUnsafeMutableBufferPointer { buf -> Int in
            llama_state_seq_load_file(context, url.path, 0,
                                      buf.baseAddress, buf.count, &loadedCount)
        }
        guard loadedBytes > 0, loadedCount == expectedTokens.count,
              loadedTokens == expectedTokens else {
            llama_memory_clear(llama_get_memory(context), true)
            return false
        }
        if let data = currentStateData() {
            prefixCache = PrefixCache(key: key, tokens: expectedTokens, stateData: data)
        }
        return true
    }

    /// Captures the current seq-0 state (just after prefix
    /// prefill) into memory and the state file. Best effort:
    /// failures only cost speed, never correctness.
    private func storePrefixState(key: String, tokens: [llama_token]) {
        guard let context else { return }
        guard let data = currentStateData() else { return }
        prefixCache = PrefixCache(key: key, tokens: tokens, stateData: data)
        let fileURL = prefixCacheFileURL(key: key)
        var mutableTokens = tokens
        // Release header: returns size_t bytes written (0 = failed).
        _ = mutableTokens.withUnsafeMutableBufferPointer { buf -> Int in
            llama_state_seq_save_file(context, fileURL.path, 0,
                                      buf.baseAddress, buf.count)
        }
        // Keep only the current prefix state file (each is large).
        let dir = fileURL.deletingLastPathComponent()
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for file in files where file.lastPathComponent.hasPrefix("prefix-") && file != fileURL {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private func currentStateData() -> Data? {
        guard let context else { return nil }
        let size = llama_state_seq_get_size(context, 0)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let written = data.withUnsafeMutableBytes { raw -> Int in
            guard let base = raw.baseAddress else { return 0 }
            return llama_state_seq_get_data(context, base.assumingMemoryBound(to: UInt8.self), size, 0)
        }
        guard written == size else { return nil }
        return data
    }

    private func setStateData(_ data: Data) -> Bool {
        guard let context else { return false }
        let restored = data.withUnsafeBytes { raw -> Int in
            guard let base = raw.baseAddress else { return 0 }
            return llama_state_seq_set_data(context, base.assumingMemoryBound(to: UInt8.self), data.count, 0)
        }
        // Header contract: positive = ok, zero = failed to load.
        if restored == 0 {
            llama_memory_clear(llama_get_memory(context), true)
            return false
        }
        return true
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
