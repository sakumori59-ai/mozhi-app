import Foundation
import UIKit
import llama

/// The vision boundary the engine calls: describe an image in
/// words she can react to. The real route is llama.cpp mtmd
/// (vision GGUF + mmproj projector, imported like the chat
/// model); MtmdVisionEngine below runs it through the C API
/// shipped inside the official llama XCFramework (mtmd.h is
/// part of the `llama` module). Without model files the
/// placeholder answers honestly instead of pretending to see.
protocol VisionServicing: AnyObject {
    /// True only when a vision model + projector are imported
    /// AND the mtmd binding can actually run them.
    var isReady: Bool { get }
    var statusLine: String { get }
    func describe(image: UIImage, prompt: String) async -> String
}

struct VisionModelFile: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let url: URL
    let isProjector: Bool
    var sizeText: String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

/// Placeholder engine: no fake seeing. Tells iuL plainly that
/// the vision model is not in yet and asks him to describe.
final class PlaceholderVisionEngine: VisionServicing {
    var isReady: Bool { false }
    var statusLine: String { "视觉模型还没导入，我暂时看不懂图。" }

    func describe(image: UIImage, prompt: String) async -> String {
        "图我收到了，但视觉模型还没导入，我看不懂画面。你跟我说说图里是什么，我陪你聊。等视觉模型装好，我就能自己看了。"
    }
}

/// Real vision engine over llama.cpp mtmd (C API in the
/// official XCFramework's `llama` module; verified against
/// b13099 headers + ios-arm64 binary symbols).
///
/// Flow per describe() call: load VL model + context, init
/// mtmd from the mmproj projector, build an mtmd_bitmap from
/// the image's RGB pixels, mtmd_tokenize (image marker +
/// ChatML prompt), mtmd_helper_eval_chunks into the llama
/// context, then sample a short Chinese description with
/// llama_decode. Model and contexts are freed after each
/// call: the chat 4B may also be resident, and keeping a
/// second model loaded risks the iOS per-app memory cap.
/// The price is a few seconds of load time per look, which
/// the status line states honestly. Every failure returns
/// its real layer; nothing is fabricated.
actor MtmdVisionEngine {
    func describe(image: UIImage, prompt: String,
                  modelPath: String, projectorPath: String) -> String {
        guard let rgb = Self.rgbBytes(from: image) else {
            return "这张图我读不出来（图片数据坏了？）。换一张试试，或者你跟我说说图里是什么。"
        }

        llama_backend_init()

        var modelParams = llama_model_default_params()
        modelParams.n_gpu_layers = 999   // full Metal offload
        guard let model = llama_model_load_from_file(modelPath, modelParams) else {
            return "视觉模型加载失败（文件损坏，或不是视觉 GGUF？）。我先看不了，你跟我说说图里是什么。"
        }
        defer { llama_model_free(model) }
        guard let vocab = llama_model_get_vocab(model) else {
            return "视觉模型读不出词表，这个文件可能不对。"
        }

        var ctxParams = llama_context_default_params()
        ctxParams.n_ctx = 4096
        ctxParams.n_batch = 512
        ctxParams.type_k = GGML_TYPE_Q8_0
        ctxParams.type_v = GGML_TYPE_Q8_0
        ctxParams.n_threads = Int32(max(1, ProcessInfo.processInfo.activeProcessorCount - 1))
        guard let context = llama_init_from_model(model, ctxParams) else {
            return "视觉上下文建不起来（内存不够？）。关掉其他应用再试。"
        }
        defer { llama_free(context) }

        var mtmdParams = mtmd_context_params_default()
        mtmdParams.use_gpu = true
        mtmdParams.n_threads = Int32(max(1, ProcessInfo.processInfo.activeProcessorCount - 1))
        mtmdParams.warmup = false
        guard let mtmd = mtmd_init_from_file(projectorPath, model, mtmdParams) else {
            return "投影器（mmproj）加载失败，可能是和视觉模型不配对。换成同一个模型的 mmproj 再试。"
        }
        defer { mtmd_free(mtmd) }
        guard mtmd_support_vision(mtmd) else {
            return "这个投影器不支持看图（可能是音频版的）。换视觉版的 mmproj 再试。"
        }

        guard let bitmap = rgb.bytes.withUnsafeBufferPointer({ buf -> OpaquePointer? in
            guard let base = buf.baseAddress else { return nil }
            return mtmd_bitmap_init(UInt32(rgb.width), UInt32(rgb.height), base)
        }) else {
            return "图转成模型能读的格式时失败了。换一张试试。"
        }
        defer { mtmd_bitmap_free(bitmap) }

        let marker = String(cString: mtmd_get_marker(mtmd))
        let ask = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let question = ask.isEmpty ? "描述这张图里有什么，用中文，简短具体。" : ask
        let promptText = "<|im_start|>system\n你是莫栀，说话简短口语，用中文。<|im_end|>\n"
            + "<|im_start|>user\n\(marker)\n\(question)<|im_end|>\n"
            + "<|im_start|>assistant\n"

        guard let chunks = mtmd_input_chunks_init() else {
            return "看图管线建不起来，再试一次。"
        }
        defer { mtmd_input_chunks_free(chunks) }

        var bitmapSlot: OpaquePointer? = bitmap
        let tokenizeStatus: Int32 = promptText.withCString { cText in
            var inputText = mtmd_input_text(
                text: cText,
                text_len: promptText.utf8.count,
                add_special: false,
                parse_special: true)
            return withUnsafePointer(to: &bitmapSlot) { bitmapsPtr in
                mtmd_tokenize(mtmd, chunks, &inputText, bitmapsPtr, 1)
            }
        }
        guard tokenizeStatus == 0 else {
            return "图和问题拼不起来（mtmd_tokenize 失败 \(tokenizeStatus)）。可能是模型和投影器不配对。"
        }

        var newNPast: llama_pos = 0
        let evalStatus = mtmd_helper_eval_chunks(
            mtmd, context, chunks, 0, 0, 512, true, &newNPast)
        guard evalStatus == 0 else {
            return "画面编码失败（mtmd eval 失败 \(evalStatus)）。换一张图或重启应用再试。"
        }

        return generateDescription(context: context, vocab: vocab)
    }

    /// Samples up to 256 tokens of description from the context
    /// the image was just evaluated into. Temperature 0.7 /
    /// top-p 0.9, same family as chat; stops on EOG or the
    /// ChatML end token.
    private func generateDescription(context: OpaquePointer,
                                     vocab: OpaquePointer) -> String {
        var rng = SplitMix64(seed: UInt64.random(in: UInt64.min...UInt64.max))
        var pendingBytes: [UInt8] = []
        var text = ""

        for _ in 0..<256 {
            guard let logitsPtr = llama_get_logits_ith(context, -1) else { break }
            let nVocab = Int(llama_vocab_n_tokens(vocab))
            let logits = Array(UnsafeBufferPointer(start: logitsPtr, count: nVocab))
            let token = sample(logits: logits, rng: &rng)
            if llama_vocab_is_eog(vocab, token) { break }

            pendingBytes.append(contentsOf: pieceBytes(vocab: vocab, token: token))
            let (decoded, consumed) = decodeUTF8Prefix(pendingBytes)
            if consumed > 0 {
                pendingBytes.removeFirst(consumed)
                text += decoded
                if let end = text.range(of: "<|im_end|>") {
                    text = String(text[..<end.lowerBound])
                    break
                }
            }

            var next = [token]
            let rc = next.withUnsafeMutableBufferPointer { buf -> Int32 in
                let batch = llama_batch_get_one(buf.baseAddress, 1)
                return llama_decode(context, batch)
            }
            guard rc == 0 else { break }
        }

        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty
            ? "我看了一眼，但没说出个所以然。你跟我说说图里是什么，我陪你聊。"
            : cleaned
    }

    private func sample(logits: [Float], rng: inout SplitMix64) -> llama_token {
        let temperature: Float = 0.7
        let topP: Float = 0.9
        let maxLogit = logits.max() ?? 0
        var probs = logits.map { exp(($0 - maxLogit) / temperature) }
        let sum = probs.reduce(0, +)
        guard sum > 0 else { return 0 }
        for i in probs.indices { probs[i] /= sum }
        var candidates = probs.enumerated()
            .filter { $0.element > 0 }
            .map { (token: llama_token($0.offset), prob: $0.element) }
        candidates.sort { $0.prob > $1.prob }
        var kept: [(token: llama_token, prob: Float)] = []
        var cumulative: Float = 0
        for candidate in candidates {
            kept.append(candidate)
            cumulative += candidate.prob
            if cumulative >= topP { break }
        }
        guard !kept.isEmpty else { return 0 }
        let keptSum = kept.reduce(Float(0)) { $0 + $1.prob }
        var draw = Float(rng.nextUnit()) * keptSum
        for candidate in kept {
            draw -= candidate.prob
            if draw <= 0 { return candidate.token }
        }
        return kept[kept.count - 1].token
    }

    private func pieceBytes(vocab: OpaquePointer, token: llama_token) -> [UInt8] {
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

    /// UIImage -> packed RGB888 (mtmd_bitmap_init's layout),
    /// long edge capped at 1024 to bound encode cost.
    private static func rgbBytes(from image: UIImage,
                                 maxEdge: CGFloat = 1024)
        -> (bytes: [UInt8], width: Int, height: Int)? {
        guard let cgImage = image.cgImage else { return nil }
        let srcW = cgImage.width
        let srcH = cgImage.height
        guard srcW > 0, srcH > 0 else { return nil }
        let scale = min(1, maxEdge / CGFloat(max(srcW, srcH)))
        let width = max(1, Int(CGFloat(srcW) * scale))
        let height = max(1, Int(CGFloat(srcH) * scale))

        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
        let ok: Bool = rgba.withUnsafeMutableBufferPointer { buf in
            guard let ctx = CGContext(
                data: buf.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4,
                space: colorSpace, bitmapInfo: bitmapInfo) else { return false }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }

        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        for i in 0..<(width * height) {
            rgb[i * 3] = rgba[i * 4]
            rgb[i * 3 + 1] = rgba[i * 4 + 1]
            rgb[i * 3 + 2] = rgba[i * 4 + 2]
        }
        return (rgb, width, height)
    }
}

/// Owns vision-model files and routes describe() to the real
/// mtmd engine when a vision GGUF + mmproj pair is imported.
/// Model files share the LLM import route (Documents/Models).
/// Without the pair, describe() stays with the honest
/// placeholder.
@MainActor
final class VisionService: ObservableObject, VisionServicing {
    static let shared = VisionService()

    @Published private(set) var modelFiles: [VisionModelFile] = []
    private let placeholder = PlaceholderVisionEngine()
    private let mtmdEngine = MtmdVisionEngine()

    private init() {
        refresh()
    }

    var modelsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Models", isDirectory: true)
    }

    var projector: VisionModelFile? {
        modelFiles.first { $0.isProjector }
    }

    var visionModel: VisionModelFile? {
        modelFiles.first { !$0.isProjector }
    }

    /// Both halves of the pair imported: vision GGUF + mmproj.
    var hasFiles: Bool { projector != nil && visionModel != nil }

    /// The mtmd binding is wired; ready means the file pair is in.
    var isReady: Bool { hasFiles }

    var statusLine: String {
        if hasFiles {
            return "视觉模型已就绪（\(visionModel?.name ?? "") + 投影器）。发图或点「让她看看」我就能看，第一次看要加载模型，稍等几秒。"
        }
        if projector != nil {
            return "投影器（mmproj）已导入，还差视觉模型 GGUF。"
        }
        if visionModel != nil {
            return "视觉模型已导入，还差投影器文件（文件名带 mmproj 的 .gguf）。"
        }
        return "视觉模型还没导入，我暂时看不懂图。模型在电脑下好传手机，从这里导入视觉 GGUF 和 mmproj 投影器。"
    }

    func describe(image: UIImage, prompt: String) async -> String {
        guard let model = visionModel, let projector else {
            return await placeholder.describe(image: image, prompt: prompt)
        }
        return await mtmdEngine.describe(
            image: image, prompt: prompt,
            modelPath: model.url.path, projectorPath: projector.url.path)
    }

    // MARK: - File management (shared Models directory)

    func refresh() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var found: [VisionModelFile] = []
        for dir in [modelsDirectory, docs] {
            let contents = (try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles])) ?? []
            for url in contents where url.pathExtension.lowercased() == "gguf" {
                let name = url.lastPathComponent
                let lower = name.lowercased()
                let isProjector = lower.contains("mmproj")
                let looksVision = isProjector
                    || lower.contains("vl") || lower.contains("vision")
                    || lower.contains("llava") || lower.contains("minicpm-v")
                guard looksVision else { continue }
                if !found.contains(where: { $0.name == name }) {
                    found.append(VisionModelFile(name: name, url: url,
                                                 isProjector: isProjector))
                }
            }
        }
        modelFiles = found.sorted { $0.name < $1.name }
    }

    /// Imports a vision GGUF or mmproj file into Documents/Models.
    /// Returns an error line, or nil on success.
    func importVisionFile(from url: URL) -> String? {
        let name = url.lastPathComponent
        guard name.lowercased().hasSuffix(".gguf") else {
            return "视觉模型文件要是 .gguf。"
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try FileManager.default.createDirectory(at: modelsDirectory,
                                                    withIntermediateDirectories: true)
            let destination = modelsDirectory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: url, to: destination)
            refresh()
            return nil
        } catch {
            return "导入没成：\(error.localizedDescription)"
        }
    }

    func delete(_ file: VisionModelFile) {
        try? FileManager.default.removeItem(at: file.url)
        refresh()
    }

    /// Saves a chat photo into Documents/Images and returns its
    /// Documents-relative path for ChatMessage.imagePath.
    static func saveChatImage(_ image: UIImage) -> String? {
        guard let data = image.jpegData(compressionQuality: 0.85) else { return nil }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "chat-\(Int(Date().timeIntervalSince1970)).jpg"
        let url = dir.appendingPathComponent(name)
        guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return "Images/\(name)"
    }
}
