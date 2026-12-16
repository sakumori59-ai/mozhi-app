import Foundation
import AVFoundation
import Speech
import whisper

/// Outcome of one transcription attempt. `text == nil` is an
/// honest failure; `note` says which layer stopped and why.
struct TranscriptionOutcome {
    let text: String?
    /// "whisper（ggml-small.bin）" / "系统离线识别" / nil on failure.
    let engine: String?
    let note: String
}

/// Errors from the audio decode layer, each carrying the honest
/// reason shown in the bubble.
enum AudioDecodeError: Error {
    case unsupported(String)
    case readerFailed(String)
    case empty

    var message: String {
        switch self {
        case .unsupported(let detail): return "这段音频解不开：\(detail)"
        case .readerFailed(let detail): return "这段音频解不开：\(detail)"
        case .empty: return "抓到的音频是空的"
        }
    }
}

/// Decodes captured web audio (HLS TS / fMP4 / progressive
/// mp4/m4a/aac) into 16 kHz mono Float32 PCM, the format both
/// whisper.cpp and SFSpeechRecognizer accept. Audio lives in a
/// temporary file only for the decode and is deleted afterwards;
/// nothing is kept or uploaded.
enum AudioDecoder {
    static let targetSampleRate = 16000.0

    static func decodeToPCM(data: Data, format: String) async throws -> [Float] {
        guard !data.isEmpty else { throw AudioDecodeError.empty }
        let ext: String
        switch format {
        case "hls-ts": ext = "ts"
        case "hls-fmp4", "mp4", "m4s": ext = "mp4"
        case "m4a": ext = "m4a"
        case "aac": ext = "aac"
        case "mp3": ext = "mp3"
        default: ext = "mp4"
        }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mozhi-audio-\(UUID().uuidString).\(ext)")
        try data.write(to: tempURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        // Direct reader first; MPEG-TS and some fMP4 concatenations
        // only open through an export pass, so fall back to
        // exporting an .m4a and reading that. Both temp files are
        // deleted before returning.
        do {
            return try await readPCM(from: tempURL)
        } catch {
            let exportedURL = try await exportToM4A(from: tempURL)
            defer { try? FileManager.default.removeItem(at: exportedURL) }
            return try await readPCM(from: exportedURL)
        }
    }

    private static func readPCM(from url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let tracks: [AVAssetTrack]
        do {
            tracks = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            throw AudioDecodeError.readerFailed("读不到音频轨（\(error.localizedDescription)）")
        }
        guard let track = tracks.first else {
            throw AudioDecodeError.unsupported("文件里没有音频轨")
        }
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw AudioDecodeError.readerFailed(error.localizedDescription)
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: targetSampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: true
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw AudioDecodeError.unsupported("解码器不接受这个音频格式")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw AudioDecodeError.readerFailed(
                reader.error?.localizedDescription ?? "解码启动失败")
        }
        var samples: [Float] = []
        samples.reserveCapacity(Int(targetSampleRate) * 35)
        while reader.status == .reading {
            guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            let length = CMBlockBufferGetDataLength(blockBuffer)
            guard length > 0 else { continue }
            var bytes = [UInt8](repeating: 0, count: length)
            let status = CMBlockBufferCopyDataBytes(
                blockBuffer, atOffset: 0, dataLength: length, destination: &bytes)
            guard status == noErr else { continue }
            bytes.withUnsafeBufferPointer { raw in
                raw.baseAddress?.withMemoryRebound(
                    to: Float.self, capacity: length / MemoryLayout<Float>.size) { floats in
                    samples.append(contentsOf: UnsafeBufferPointer(
                        start: floats, count: length / MemoryLayout<Float>.size))
                }
            }
        }
        if reader.status == .failed {
            throw AudioDecodeError.readerFailed(
                reader.error?.localizedDescription ?? "解码中途失败")
        }
        guard !samples.isEmpty else { throw AudioDecodeError.empty }
        return samples
    }

    private static func exportToM4A(from url: URL) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(
            asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw AudioDecodeError.unsupported("系统导出器不可用")
        }
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mozhi-audio-export-\(UUID().uuidString).m4a")
        session.outputURL = outputURL
        session.outputFileType = .m4a
        await session.export()
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: outputURL)
            throw AudioDecodeError.readerFailed(
                session.error?.localizedDescription ?? "音频导出失败")
        }
        return outputURL
    }
}

/// whisper.cpp engine, isolated in an actor because the C context
/// is not thread-safe. The context is cached per model path so
/// repeated 30-second windows do not reload the model.
actor WhisperEngine {
    private var context: OpaquePointer?
    private var loadedPath: String?

    func transcribe(samples: [Float], modelPath: String) -> String? {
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

/// System speech-recognition fallback for when no whisper model
/// has been imported yet. Uses on-device recognition when the
/// phone has the Chinese offline pack; otherwise the recognizer
/// may need network, and any failure is reported honestly.
enum SpeechFallbackTranscriber {
    static func transcribe(samples: [Float]) async -> TranscriptionOutcome {
        let authorized = await requestAuthorization()
        guard authorized else {
            return TranscriptionOutcome(
                text: nil, engine: nil,
                note: "语音识别没授权，先在设置里导入 whisper 模型，或去系统设置允许语音识别")
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.isAvailable else {
            return TranscriptionOutcome(
                text: nil, engine: nil,
                note: "系统语音识别现在不可用，先在设置里导入 whisper 模型")
        }
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: AudioDecoder.targetSampleRate,
            channels: 1, interleaved: false) else {
            return TranscriptionOutcome(text: nil, engine: nil, note: "音频格式建不起来")
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        let chunkSize = 4096
        var offset = 0
        while offset < samples.count {
            let count = min(chunkSize, samples.count - offset)
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { break }
            buffer.frameLength = AVAudioFrameCount(count)
            if let channel = buffer.floatChannelData?[0] {
                samples.withUnsafeBufferPointer { source in
                    channel.update(from: source.baseAddress!.advanced(by: offset), count: count)
                }
            }
            request.append(buffer)
            offset += count
        }
        request.endAudio()

        let gate = ResumeGate()
        return await withCheckedContinuation { continuation in
            var task: SFSpeechRecognitionTask?
            task = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    let text = result.bestTranscription.formattedString
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if gate.claim() {
                        continuation.resume(returning: TranscriptionOutcome(
                            text: text.isEmpty ? nil : text,
                            engine: text.isEmpty ? nil : "系统离线识别",
                            note: text.isEmpty ? "这段没听出说话内容" : "系统离线识别"))
                    }
                    return
                }
                if error != nil {
                    if gate.claim() {
                        continuation.resume(returning: TranscriptionOutcome(
                            text: nil, engine: nil,
                            note: "系统识别失败：\(error!.localizedDescription)。导入 whisper 模型后可离线转写"))
                    }
                    return
                }
            }
            // Hard timeout so a stuck recognizer cannot hang the bubble.
            DispatchQueue.global().asyncAfter(deadline: .now() + 30) {
                if gate.claim() {
                    task?.cancel()
                    continuation.resume(returning: TranscriptionOutcome(
                        text: nil, engine: nil,
                        note: "系统识别超时。导入 whisper 模型后可离线转写"))
                }
            }
        }
    }

    private static func requestAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }
}

/// Resume-once guard for continuation-based async wrappers.
final class ResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

/// Facade the browser calls: captured audio bytes in, transcript
/// (or an honest failure note) out. Whisper model files live in
/// Documents/Models (ggml-*.bin), imported the same way as the
/// LLM GGUF: PC downloads, phone imports, app never downloads.
@MainActor
final class TranscribeService: ObservableObject {
    static let shared = TranscribeService()

    struct WhisperModelFile: Identifiable, Equatable {
        var id: String { name }
        let name: String
        let url: URL
        let sizeBytes: Int64
        var sizeText: String {
            ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
        }
    }

    @Published private(set) var whisperModels: [WhisperModelFile] = []
    @Published private(set) var statusLine: String = "whisper 模型还没导入"

    private let engine = WhisperEngine()

    private init() { refresh() }

    var modelsDirectory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Models", isDirectory: true)
    }

    /// Preferred model: small (best Chinese quality/speed balance
    /// on iPhone 15 Pro), then base, then tiny, then any other.
    var currentWhisperModel: WhisperModelFile? {
        let preference = ["small", "base", "tiny"]
        for key in preference {
            if let match = whisperModels.first(where: { $0.name.lowercased().contains(key) }) {
                return match
            }
        }
        return whisperModels.first
    }

    func refresh() {
        let fm = FileManager.default
        try? fm.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var found: [WhisperModelFile] = []
        for directory in [modelsDirectory, documents] {
            let contents = (try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles])) ?? []
            for url in contents where url.pathExtension.lowercased() == "bin"
                && url.lastPathComponent.lowercased().hasPrefix("ggml-") {
                if found.contains(where: { $0.name == url.lastPathComponent }) { continue }
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                found.append(WhisperModelFile(
                    name: url.lastPathComponent, url: url, sizeBytes: Int64(size)))
            }
        }
        whisperModels = found.sorted { $0.name < $1.name }
        if let model = currentWhisperModel {
            statusLine = "whisper 模型 \(model.name)（\(model.sizeText)）已就绪"
        } else {
            statusLine = "whisper 模型还没导入。没模型时用系统离线识别兜底。"
        }
    }

    /// Copies a picked ggml-*.bin into Documents/Models.
    /// Returns an error message on failure.
    func importWhisperModel(from pickedURL: URL) -> String? {
        let scoped = pickedURL.startAccessingSecurityScopedResource()
        defer { if scoped { pickedURL.stopAccessingSecurityScopedResource() } }
        guard pickedURL.lastPathComponent.lowercased().hasPrefix("ggml-"),
              pickedURL.pathExtension.lowercased() == "bin" else {
            return "这不是 whisper 模型文件（要 ggml- 开头的 .bin）"
        }
        let destination = modelsDirectory.appendingPathComponent(pickedURL.lastPathComponent)
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: pickedURL, to: destination)
        } catch {
            return "whisper 模型导入没成：\(error.localizedDescription)"
        }
        refresh()
        return nil
    }

    func deleteWhisperModel(_ model: WhisperModelFile) {
        try? FileManager.default.removeItem(at: model.url)
        refresh()
    }

    /// Full pipeline: decode captured bytes to 16 kHz PCM, then
    /// whisper when a model exists, else the system fallback.
    /// Every layer reports its own honest failure.
    func transcribeAudio(data: Data, format: String) async -> TranscriptionOutcome {
        let samples: [Float]
        do {
            samples = try await AudioDecoder.decodeToPCM(data: data, format: format)
        } catch let error as AudioDecodeError {
            return TranscriptionOutcome(text: nil, engine: nil, note: error.message)
        } catch {
            return TranscriptionOutcome(
                text: nil, engine: nil, note: "这段音频解不开：\(error.localizedDescription)")
        }
        guard samples.count >= 16000 else {
            return TranscriptionOutcome(text: nil, engine: nil, note: "抓到的音频太短（不到 1 秒）")
        }
        if let model = currentWhisperModel {
            if let text = await engine.transcribe(samples: samples, modelPath: model.url.path) {
                return TranscriptionOutcome(
                    text: text, engine: "whisper（\(model.name)）", note: "本地 whisper 转写")
            }
            return TranscriptionOutcome(
                text: nil, engine: nil,
                note: "whisper 没听出内容（\(model.name)）。可能是这段没人说话，或模型文件损坏")
        }
        return await SpeechFallbackTranscriber.transcribe(samples: samples)
    }
}
