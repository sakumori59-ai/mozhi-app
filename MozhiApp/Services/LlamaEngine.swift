import Foundation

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
            return "模型还没装好。把 GGUF 模型文件放进 app 的 Documents 文件夹，或在设置里下载。"
        case .modelLoadFailed(let detail):
            return "模型加载失败：\(detail)"
        case .generationFailed(let detail):
            return "生成失败：\(detail)"
        }
    }
}

/// The inference boundary. The real implementation wraps llama.cpp
/// (see docs/llama-integration-plan.md); StubEngine lets the whole
/// UI run before the model lands on the phone.
protocol ChatEngine: AnyObject {
    var isModelLoaded: Bool { get }
    func loadModelIfNeeded() async throws
    /// Streams raw model output (think block included). Callers run
    /// ThinkFilter on the accumulated text; nothing streams to the
    /// UI unfiltered, matching the PC hidden-thinking presentation.
    func generate(prompt: String, params: GenerationParams) -> AsyncThrowingStream<String, Error>
}

/// Placeholder engine used until llama.cpp is wired in. Returns a
/// canned think+speech sample so the full pipeline (prompt build,
/// think filtering, retry, rendering) can be exercised in the UI.
final class StubEngine: ChatEngine {
    private(set) var isModelLoaded = false

    func loadModelIfNeeded() async throws {
        isModelLoaded = true
    }

    func generate(prompt: String, params: GenerationParams) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let sample = "他来了。先接住他，慢慢说。</think>来了？坐一会儿，我在呢。"
            // Emit in small chunks to exercise the streaming path.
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
