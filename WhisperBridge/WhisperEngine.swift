import Foundation
import whisper

/// whisper.cpp engine, isolated in its own framework target.
///
/// Why a separate target: llama.xcframework and
/// whisper.xcframework both ship ggml headers, and their
/// `ggml_type` definitions differ. Under whole-module
/// compilation (Release archive), `import llama` in one file
/// and `import whisper` in another merge into one name-lookup
/// scope and the compiler rejects the conflicting ggml_type.
/// Keeping every whisper C call inside this target means the
/// app module never imports whisper, so the two ggml
/// definitions never meet. The public API speaks only Swift
/// types ([Float], String) — no ggml type crosses the border.
///
/// The C context is not thread-safe, hence the actor. The
/// context is cached per model path so repeated 30-second
/// windows do not reload the model.
public actor WhisperEngine {
    private var context: OpaquePointer?
    private var loadedPath: String?

    public init() {}

    public func transcribe(samples: [Float], modelPath: String) -> String? {
        guard samples.count >= 16000 else { return nil } // < 1 s: nothing to hear
        if loadedPath != modelPath {
            if let context { whisper_free(context) }
            context = nil
            loadedPath = nil
            var ctxParams = whisper_context_default_params()
            ctxParams.use_gpu = true
            guard let newContext = whisper_init_from_file_with_params(modelPath, ctxParams) else {
                return nil
            }
            context = newContext
            loadedPath = modelPath
        }
        guard let context else { return nil }

        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.translate = false
        params.no_context = true
        params.single_segment = false
        params.print_progress = false
        params.print_realtime = false
        params.print_timestamps = false
        params.n_threads = Int32(max(1, ProcessInfo.processInfo.activeProcessorCount - 1))
        params.suppress_blank = true

        let status: Int32 = "zh".withCString { language in
            params.language = language
            return samples.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return -1 }
                return whisper_full(context, params, base, Int32(samples.count))
            }
        }
        guard status == 0 else { return nil }
        let segmentCount = whisper_full_n_segments(context)
        var parts: [String] = []
        for index in 0..<segmentCount {
            if let cString = whisper_full_get_segment_text(context, index) {
                let text = String(cString: cString)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { parts.append(text) }
            }
        }
        let joined = parts.joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : joined
    }
}
