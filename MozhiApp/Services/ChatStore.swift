import Foundation

/// Owns the conversation: appends his message, builds the prompt,
/// runs the engine, applies ThinkFilter with proxy-style retries,
/// appends her spoken reply. Chat history persists to Documents
/// as JSONL (one message per line) so it survives relaunches and
/// can be exported the same way the PC exports .jsonl chats.
@MainActor
final class ChatStore: ObservableObject {
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var isGenerating = false

    private var pack: MemoryPack?
    private let engine: ChatEngine

    init(engine: ChatEngine = StubEngine()) {
        self.engine = engine
        loadHistory()
    }

    func attach(memoryPack: MemoryPack?) {
        pack = memoryPack
        if messages.isEmpty, let pack {
            let wake = "宝宝，你来接我了。记忆包 v\(pack.packVersion) 在这儿，今天也陪你。"
            append(ChatMessage(role: .mozhi, text: wake))
        }
    }

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isGenerating else { return }
        append(ChatMessage(role: .iuL, text: trimmed))
        Task { await reply(to: trimmed) }
    }

    private func reply(to userText: String) async {
        guard let pack else {
            append(ChatMessage(role: .system, text: "记忆包还没加载好，等一下再说。"))
            return
        }
        isGenerating = true
        defer { isGenerating = false }

        do {
            try await engine.loadModelIfNeeded()
        } catch {
            append(ChatMessage(role: .system, text: error.localizedDescription))
            return
        }

        let history = Array(messages.dropLast())  // exclude the message just sent
        var spoken = ""
        for level in 0...2 {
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
                    raw += chunk
                }
                let result = ThinkFilter.process(raw)
                if !result.needsRetry {
                    spoken = result.spoken
                    break
                }
            } catch {
                append(ChatMessage(role: .system, text: error.localizedDescription))
                return
            }
        }
        append(ChatMessage(role: .mozhi,
                           text: spoken.isEmpty ? ThinkFilter.fallback : spoken))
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
