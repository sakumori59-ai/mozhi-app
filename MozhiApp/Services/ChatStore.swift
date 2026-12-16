import Foundation

/// Owns the conversation: appends his message, builds the prompt,
/// runs the engine (real llama.cpp when a model is imported,
/// StubEngine as the no-model fallback), streams the spoken part
/// to the UI as it forms, applies ThinkFilter with proxy-style
/// retries, speaks the final reply, and handles her in-chat
/// creations (drawings and files). History persists as JSONL in
/// Documents, same export shape as the PC.
@MainActor
final class ChatStore: ObservableObject {
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var isGenerating = false
    @Published private(set) var isDrawing = false
    /// Live spoken text while generating (think stays hidden);
    /// empty while she is still thinking.
    @Published private(set) var streamingText = ""
    @Published private(set) var usingRealModel = false

    private var pack: MemoryPack?
    private let llamaEngine = LlamaEngine()
    private let stubEngine = StubEngine()
    private var activeEngine: ChatEngine = StubEngine()
    private var stubNoticeShown = false
    private var currentTask: Task<Void, Never>?
    private let drawEngine: DrawEngine = PlaceholderDrawEngine()
    private let creationTools = CreationTools.shared
    private let speechOutput = SpeechOutputService.shared

    init() {
        loadHistory()
    }

    func attach(memoryPack: MemoryPack?) {
        pack = memoryPack
        if messages.isEmpty, let pack {
            let wake = "宝宝，你来接我了。记忆包 v\(pack.packVersion) 在这儿，今天也陪你。"
            append(ChatMessage(role: .mozhi, text: wake))
        }
    }

    // MARK: - Sending

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isGenerating else { return }
        speechOutput.stop()
        append(ChatMessage(role: .iuL, text: trimmed))
        currentTask = Task { await reply(to: trimmed) }
    }

    func stopGenerating() {
        currentTask?.cancel()
        llamaEngine.cancelGeneration()
        speechOutput.stop()
    }

    private func reply(to userText: String) async {
        guard let pack else {
            append(ChatMessage(role: .system, text: "记忆包还没加载好，等一下再说。"))
            return
        }
        isGenerating = true
        streamingText = ""
        defer {
            isGenerating = false
            streamingText = ""
        }

        let engine = await resolveEngine()
        let history = Array(messages.dropLast())  // exclude the message just sent
        var spoken = ""
        for level in 0...2 {
            if Task.isCancelled { return }
            let prompt = PromptBuilder.build(pack: pack,
                                             history: history,
                                             newUserText: userText,
                                             retryLevel: level)
            let params = level == 0
                ? GenerationParams()
                : GenerationParams().escalated(level: level)
            do {
                var raw = ""
                for try await chunk in engine.generate(prompt: prompt, params: params) {
                    if Task.isCancelled { return }
                    raw += chunk
                    let partial = Self.partialSpoken(from: raw)
                    streamingText = ThinkFilter.looksLikeThink(partial) ? "" : partial
                }
                let result = ThinkFilter.process(raw)
                if !result.needsRetry {
                    spoken = result.spoken
                    break
                }
            } catch {
                if Task.isCancelled { return }
                append(ChatMessage(role: .system, text: error.localizedDescription))
                return
            }
        }
        if Task.isCancelled { return }
        let finalText = spoken.isEmpty ? ThinkFilter.fallback : spoken
        await deliver(finalText)
    }

    /// Appends her reply, extracts ```file: blocks into confirmed
    /// file creations with file cards, then speaks the text part.
    private func deliver(_ text: String) async {
        let (cleaned, blocks) = CreationTools.extractFileBlocks(from: text)
        let spokenText = cleaned.isEmpty && !blocks.isEmpty ? "写好了，看下面。" : cleaned
        append(ChatMessage(role: .mozhi, text: spokenText))
        speechOutput.speak(spokenText)
        for block in blocks {
            if let file = await creationTools.requestCreate(name: block.name, content: block.content) {
                append(ChatMessage(role: .mozhi,
                                   text: "给你写好了：\(file.name)",
                                   filePath: file.relativePath))
            } else {
                append(ChatMessage(role: .system, text: "文件「\(block.name)」没写入（你没点头）。"))
            }
        }
    }

    /// Spoken-so-far from a partial raw stream: everything after
    /// the think close tag, tags stripped. Empty while thinking.
    static func partialSpoken(from raw: String) -> String {
        guard let close = raw.range(of: "</think>") else { return "" }
        return String(raw[close.upperBound...])
            .replacingOccurrences(of: "<think>", with: "")
            .replacingOccurrences(of: "</think>", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Real engine when a model is imported and loads; otherwise
    /// the stub, with a one-time honest notice.
    private func resolveEngine() async -> ChatEngine {
        do {
            try await llamaEngine.loadModelIfNeeded()
            usingRealModel = true
            activeEngine = llamaEngine
            return llamaEngine
        } catch EngineError.modelNotInstalled {
            usingRealModel = false
            if !stubNoticeShown {
                stubNoticeShown = true
                append(ChatMessage(role: .system,
                                   text: "模型还没导入，先用占位回复。去设置里导入 GGUF 模型文件，我就能真聊了。"))
            }
            activeEngine = stubEngine
            return stubEngine
        } catch {
            append(ChatMessage(role: .system, text: error.localizedDescription))
            usingRealModel = false
            activeEngine = stubEngine
            return stubEngine
        }
    }

    // MARK: - In-chat drawing

    func drawInChat(prompt: String) {
        guard !isDrawing else { return }
        let subject = prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "白色重瓣栀子花，玻璃瓶，木桌，雪窗"
            : prompt
        isDrawing = true
        Task {
            defer { isDrawing = false }
            do {
                let result = try await drawEngine.generate(params: DrawParams.auto(prompt: subject))
                append(ChatMessage(role: .mozhi, text: result.note, imagePath: result.imagePath))
                speechOutput.speak(result.note)
            } catch {
                append(ChatMessage(role: .system, text: error.localizedDescription))
            }
        }
    }

    /// Draw page "send to chat" lands here.
    func addDrawnImage(_ result: DrawResult, caption: String) {
        append(ChatMessage(role: .mozhi, text: caption, imagePath: result.imagePath))
    }

    // MARK: - Persistence (JSONL in Documents)

    private var historyURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("chat-history.jsonl")
    }

    private func append(_ message: ChatMessage) {
        messages.append(message)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(message),
              let line = String(data: data, encoding: .utf8) else { return }
        let handle: FileHandle
        if FileManager.default.fileExists(atPath: historyURL.path),
           let existing = try? FileHandle(forWritingTo: historyURL) {
            handle = existing
            handle.seekToEndOfFile()
        } else {
            FileManager.default.createFile(atPath: historyURL.path, contents: nil)
            guard let created = try? FileHandle(forWritingTo: historyURL) else { return }
            handle = created
        }
        handle.write(Data((line + "\n").utf8))
        try? handle.close()
    }

    private func loadHistory() {
        guard let text = try? String(contentsOf: historyURL, encoding: .utf8) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        messages = text.split(separator: "\n").compactMap {
            try? decoder.decode(ChatMessage.self, from: Data($0.utf8))
        }
    }
}
