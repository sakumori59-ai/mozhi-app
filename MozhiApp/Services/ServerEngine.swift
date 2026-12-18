import Foundation

/// Remote ChatEngine (0.4.2): streams a raw ChatML
/// completion from an Ollama or OpenAI-compatible
/// server. The prompt is PromptBuilder's exact text —
/// same assembly, same prefilled anchor, same guards
/// downstream — only the arithmetic happens on the
/// bigger machine. Any transport failure throws
/// ServerEngineError before yielding, so ChatStore
/// can fall back to the local model for the turn and
/// mark the bubble honestly.
final class ServerEngine: ChatEngine {
    private let config: ServerBrainConfig
    private var currentTask: URLSessionDataTask?
    private let lock = NSLock()
    private var cancelled = false
    private(set) var lastMetrics: SpeedMetrics?

    init(config: ServerBrainConfig) {
        self.config = config
    }

    var isModelLoaded: Bool { config.isConfigured }

    func loadModelIfNeeded() async throws {
        guard config.isConfigured else { throw ServerEngineError.notConfigured }
    }

    func cancelGeneration() {
        lock.lock()
        cancelled = true
        lock.unlock()
        currentTask?.cancel()
    }

    func generate(prompt: String,
                  params: GenerationParams) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.stream(prompt: prompt, params: params) { chunk in
                        continuation.yield(chunk)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Request assembly (mirror-tested shapes)

    /// Ollama /api/generate body: raw ChatML, streaming,
    /// sampling mirrored from GenerationParams.
    static func ollamaBody(config: ServerBrainConfig,
                           prompt: String,
                           params: GenerationParams) -> [String: Any] {
        [
            "model": config.model,
            "prompt": prompt,
            "stream": true,
            "raw": true,
            "options": [
                "temperature": Double(params.temperature),
                "top_p": Double(params.topP),
                "num_predict": params.maxTokens,
                "repeat_penalty": Double(params.repeatPenalty),
                "repeat_last_n": params.repeatLastN,
                "num_ctx": params.contextSize,
                "stop": params.stopStrings
            ]
        ]
    }

    /// OpenAI-compatible /v1/completions body (vLLM /
    /// llama.cpp server): same raw prompt, SSE stream.
    static func openAIBody(config: ServerBrainConfig,
                           prompt: String,
                           params: GenerationParams) -> [String: Any] {
        [
            "model": config.model,
            "prompt": prompt,
            "stream": true,
            "max_tokens": params.maxTokens,
            "temperature": Double(params.temperature),
            "top_p": Double(params.topP),
            "stop": params.stopStrings
        ]
    }

    /// One Ollama NDJSON line -> (text, done, truncated,
    /// evalCount, evalDurationNs).
    static func parseOllamaLine(_ line: String)
        -> (text: String, done: Bool, truncated: Bool,
            evalCount: Int?, evalDurationNs: Double?) {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            return ("", false, false, nil, nil)
        }
        let text = dict["response"] as? String ?? ""
        let done = dict["done"] as? Bool ?? false
        let reason = dict["done_reason"] as? String ?? ""
        return (text, done, reason == "length",
                (dict["eval_count"] as? NSNumber)?.intValue,
                (dict["eval_duration"] as? NSNumber)?.doubleValue)
    }

    /// One OpenAI SSE line -> (text, finished,
    /// truncated). "[DONE]" finishes cleanly.
    static func parseOpenAILine(_ line: String)
        -> (text: String, finished: Bool, truncated: Bool) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("data:") else { return ("", false, false) }
        let payload = trimmed.dropFirst(5)
            .trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return ("", true, false) }
        guard let data = payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any],
              let choices = dict["choices"] as? [[String: Any]],
              let first = choices.first else {
            return ("", false, false)
        }
        let text = first["text"] as? String ?? ""
        let finish = first["finish_reason"] as? String
        return (text, finish != nil, finish == "length")
    }

    // MARK: - Streaming

    private func stream(prompt: String,
                        params: GenerationParams,
                        yield: @escaping (String) -> Void) async throws {
        guard config.isConfigured else { throw ServerEngineError.notConfigured }
        lock.lock()
        cancelled = false
        lock.unlock()
        let path = config.kind == .ollama ? "/api/generate" : "/v1/completions"
        guard let url = config.endpoint(path) else {
            throw ServerEngineError.unreachable("地址不对：\(config.baseURL)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key = config.apiKey, !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let body = config.kind == .ollama
            ? Self.ollamaBody(config: config, prompt: prompt, params: params)
            : Self.openAIBody(config: config, prompt: prompt, params: params)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        // First-byte patience: a cold server model load
        // can take a while; the checklist fill gets a
        // shorter leash so a dead server falls back fast.
        request.timeoutInterval = params.maxTokens <= 32 ? 12 : 45

        let started = Date()
        var firstTokenMs: Double?
        var generatedTokens = 0
        var truncated = false
        var evalTokPerSec: Double?

        let session = URLSession(configuration: .default)
        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw ServerEngineError.unreachable(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            var bodyText = ""
            for try await line in bytes.lines {
                bodyText += line
                if bodyText.count > 300 { break }
            }
            throw ServerEngineError.httpStatus(http.statusCode, bodyText)
        }
        do {
            for try await line in bytes.lines {
                lock.lock()
                let stop = cancelled
                lock.unlock()
                if stop || Task.isCancelled { throw CancellationError() }
                if line.isEmpty { continue }
                switch config.kind {
                case .ollama:
                    let parsed = Self.parseOllamaLine(line)
                    if !parsed.text.isEmpty {
                        if firstTokenMs == nil {
                            firstTokenMs = Date().timeIntervalSince(started) * 1000
                        }
                        generatedTokens += 1
                        yield(parsed.text)
                    }
                    if parsed.done {
                        truncated = parsed.truncated
                        if let count = parsed.evalCount,
                           let duration = parsed.evalDurationNs, duration > 0 {
                            generatedTokens = count
                            evalTokPerSec = Double(count) / (duration / 1_000_000_000)
                        }
                    }
                case .openAI:
                    let parsed = Self.parseOpenAILine(line)
                    if !parsed.text.isEmpty {
                        if firstTokenMs == nil {
                            firstTokenMs = Date().timeIntervalSince(started) * 1000
                        }
                        generatedTokens += 1
                        yield(parsed.text)
                    }
                    if parsed.finished { truncated = parsed.truncated }
                }
            }
        } catch let error as CancellationError {
            throw error
        } catch {
            if Task.isCancelled { throw CancellationError() }
            // A mid-stream drop after tokens flowed is a
            // truncated reply (ChatStore keeps the
            // partial); before any token it is a dead
            // server and the turn falls back locally.
            if generatedTokens == 0 {
                throw ServerEngineError.unreachable(error.localizedDescription)
            }
            truncated = true
        }
        let elapsed = Date().timeIntervalSince(started)
        let tokPerSec = evalTokPerSec
            ?? (elapsed > 0 ? Double(generatedTokens) / elapsed : 0)
        lastMetrics = SpeedMetrics(
            mode: params.isReaction ? "气泡反应" : "聊天",
            prefillMs: firstTokenMs ?? elapsed * 1000,
            firstTokenMs: firstTokenMs ?? elapsed * 1000,
            firstVisibleTokenMs: firstTokenMs,
            tokensPerSecond: tokPerSec,
            promptTokens: 0,
            generatedTokens: generatedTokens,
            prefixCacheHit: false,
            recordedAt: Date(),
            truncated: truncated ? true : nil)
        lastMetrics?.save()
    }
}
