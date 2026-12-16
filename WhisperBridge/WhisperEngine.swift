import Foundation

/// whisper.cpp engine, isolated in its own framework target
/// behind a C shim (WhisperBridge.h / WhisperShim.c).
///
/// Why the shim: llama.xcframework and whisper.xcframework
/// both ship ggml headers, and their `ggml_type`/`ggml_op`
/// definitions differ. A Swift module that does
/// `import whisper` records whisper as a required clang
/// module, so any target importing that Swift module makes
/// the clang importer load whisper's ggml.h alongside
/// llama's — and the two definitions collide at SwiftCompile
/// time, even if the app target itself never links whisper.
/// The C shim breaks that chain: whisper.h is included only
/// inside WhisperShim.c's C compilation unit, this file sees
/// only the shim's own C declarations (opaque context,
/// Float/String-level API), and no ggml type ever enters a
/// Swift module graph. The app target therefore only ever
/// loads llama's ggml.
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
            if let context { WBWhisperFree(context) }
            context = nil
            loadedPath = nil
            guard let newContext = WBWhisperCreate(modelPath) else {
                return nil
            }
            context = newContext
            loadedPath = modelPath
        }
        guard let context else { return nil }

        let nThreads = Int32(max(1, ProcessInfo.processInfo.activeProcessorCount - 1))
        let status: Int32 = "zh".withCString { language in
            samples.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return -1 }
                return WBWhisperTranscribe(context, base, Int32(samples.count), language, nThreads)
            }
        }
        guard status == 0 else { return nil }
        let segmentCount = WBWhisperSegmentCount(context)
        var parts: [String] = []
        for index in 0..<segmentCount {
            if let cString = WBWhisperSegmentText(context, index) {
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
