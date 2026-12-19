import Foundation
import UIKit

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
    /// Conversation threads (0.4.2), most recent first.
    @Published private(set) var conversations: [Conversation] = []
    @Published private(set) var currentConversationID: UUID?
    /// Threads with a generation in flight (usage-logic
    /// round): switching threads mid-generation no
    /// longer blocks or loses the reply — it finishes
    /// into its own thread and lands as unread there.
    @Published private(set) var generatingIDs: Set<UUID> = []
    /// The thread currently on screen (ChatView sets
    /// it on appear/disappear). Her messages landing
    /// in any other thread count as unread; read-
    /// aloud only speaks for the open thread.
    @Published private(set) var openConversationID: UUID?
    @Published private(set) var isDrawing = false
    /// Live spoken text per generating thread (think
    /// stays hidden); empty while she is still
    /// thinking.
    @Published private(set) var streamingTexts: [UUID: String] = [:]
    /// Why a turn failed, keyed by his message id;
    /// shown under the failed bubble. In-memory only
    /// — the retry affordance itself persists.
    @Published private(set) var failedReasons: [UUID: String] = [:]
    /// Unsent composer text per thread, restored on
    /// re-entry (usage-logic round).
    @Published private(set) var drafts: [UUID: String] = [:]
    @Published private(set) var usingRealModel = false

    /// Whether the thread on screen is generating.
    var isGenerating: Bool {
        currentConversationID.map { generatingIDs.contains($0) } ?? false
    }

    /// Streaming text of the thread on screen.
    var streamingText: String {
        currentConversationID.flatMap { streamingTexts[$0] } ?? ""
    }

    func isGenerating(in conversationID: UUID) -> Bool {
        generatingIDs.contains(conversationID)
    }

    /// Total unread across threads (聊天 tab badge).
    var totalUnread: Int {
        conversations.reduce(0) { $0 + $1.unread }
    }
    /// Co-browsing bubble reaction, streamed token by token.
    @Published private(set) var reactionText = ""
    @Published private(set) var isReacting = false
    /// Timings of the most recent generation (speed layer).
    @Published private(set) var lastMetrics: SpeedMetrics?

    private var pack: MemoryPack?
    private let llamaEngine = LlamaEngine()
    private let stubEngine = StubEngine()
    private var activeEngine: ChatEngine = StubEngine()
    private var stubNoticeShown = false
    /// In-flight reply tasks keyed by thread.
    private var currentTasks: [UUID: Task<Void, Never>] = [:]
    /// The thread whose generation currently holds
    /// the (serial) engine; stop only cancels the
    /// engine when it is this thread's turn.
    private var activeGenerationID: UUID?
    /// Per-thread message-text cache for list search;
    /// invalidated whenever a thread gains a message.
    private var searchTextCache: [UUID: [String]] = [:]
    private var reactionTask: Task<Void, Never>?
    /// Streaming UI flush throttle: first spoken token lands
    /// immediately, later refreshes merge at ~30ms intervals.
    private var lastStreamFlush = Date.distantPast
    private var lastReactionFlush = Date.distantPast
    private let drawEngine: DrawEngine = PlaceholderDrawEngine()
    private let creationTools = CreationTools.shared
    private let speechOutput = SpeechOutputService.shared
    private let reminderService = ReminderService.shared
    private let searchTool = WebSearchTool.shared
    private let visionService = VisionService.shared
    private let songLibrary = SongLibrary.shared
    private let coverService = CoverService.shared

    init() {
        loadConversations()
        loadDrafts()
        // Sync outcomes surface as centered system
        // lines in the open thread (usage-logic
        // round), not only in Settings.
        SyncService.shared.onNotice = { [weak self] text in
            self?.appendSystemNotice(text)
        }
    }

    /// A centered system line in the current thread
    /// (sync results and the like). System lines
    /// never bump recency, preview, or unread.
    func appendSystemNotice(_ text: String) {
        append(ChatMessage(role: .system, text: text))
    }

    /// Option-card demo (0.4.7): drops a her-message
    /// carrying tappable options into the current
    /// thread so iuL can see the dashed card and
    /// the ✓✓ state without waiting for the server
    /// to emit one. Real option cards arrive either
    /// as ChatMessage.options or inline in her text
    /// as `[[选项: A|B|C]]`.
    func appendOptionsDemo() {
        append(ChatMessage(
            role: .mozhi,
            text: "给你看个选项卡的样子：选一个，我照着走。",
            options: ["先聊聊今天的事", "一起刷一会儿", "看看服务器身体"]))
    }

    func attach(memoryPack: MemoryPack?) {
        pack = memoryPack
        if messages.isEmpty, conversations.count <= 1, let pack {
            _ = pack
            let wake = "宝宝，你来接我了。今天也陪你。"
            append(ChatMessage(role: .mozhi, text: wake))
        }
    }

    // MARK: - Launch warmup, absence greeting, pregeneration

    private var didWarmupThisLaunch = false
    private static let lastOpenedKey = "chat.lastOpenedAt"

    /// Runs once per launch (0.2.9): warm the engine (model +
    /// prefix KV cache) before iuL types, let her speak first
    /// when he has been away over 6 hours, then pre-generate
    /// tomorrow's morning/evening greeting lines in her own
    /// words and reschedule the notifications with them.
    /// Everything here is best-effort and never blocks chat:
    /// the engine queue serializes against real replies.
    func warmupAndGreet() {
        guard !didWarmupThisLaunch, let pack else { return }
        didWarmupThisLaunch = true
        let defaults = UserDefaults.standard
        let lastOpened = (defaults.object(forKey: Self.lastOpenedKey) as? Double)
            .map { Date(timeIntervalSince1970: $0) }
        let absenceHours = lastOpened.map { Date().timeIntervalSince($0) / 3600 } ?? 0
        defaults.set(Date().timeIntervalSince1970, forKey: Self.lastOpenedKey)
        MoodService.shared.noteOpenedAfterAbsence(hours: absenceHours)

        Task {
            let engine = await resolveEngine()
            let prefixParts = PromptBuilder.buildParts(pack: pack,
                                                       history: [],
                                                       newUserText: "")
            await engine.warmup(staticPrefix: prefixParts.staticPrefix)
            if absenceHours >= 6, usingRealModel,
               let target = proactiveConversationID,
               !loadMessages(for: target).isEmpty {
                await speakFirstAfterAbsence(engine: engine, hours: absenceHours,
                                             conversationID: target)
            }
            if usingRealModel {
                await pregenerateGreetings(engine: engine)
            }
        }
    }

    /// She speaks first after a long absence: one generated
    /// line in her voice, appended to the most recent
    /// thread (usage-logic round: proactive lines land
    /// in their thread and count unread until opened).
    private func speakFirstAfterAbsence(engine: ChatEngine, hours: Double,
                                        conversationID: UUID) async {
        guard let pack, !generatingIDs.contains(conversationID) else { return }
        let seed = "（他隔了 \(Int(hours)) 个小时刚打开 app 来找你。你先开口说一句，像等了他很久又有点想他，别太长。）"
        let history = Array(loadMessages(for: conversationID).suffix(6))
        let parts = PromptBuilder.buildParts(pack: pack,
                                             history: history,
                                             newUserText: seed,
                                             moodLine: MoodService.shared.promptLine)
        var params = GenerationParams()
        params.maxTokens = 120
        var raw = ""
        do {
            for try await chunk in engine.generate(parts: parts, params: params) {
                raw += chunk
            }
        } catch {
            return
        }
        let spoken = ThinkFilter.process(raw).spoken
        guard !spoken.isEmpty else { return }
        append(ChatMessage(role: .mozhi, text: spoken), to: conversationID)
        if openConversationID == conversationID {
            speechOutput.speak(spoken)
        }
    }

    /// Pre-generates the next morning and evening greeting
    /// lines (her words, not canned copy) and reschedules the
    /// notifications to carry them.
    private func pregenerateGreetings(engine: ChatEngine) async {
        guard let pack else { return }
        func oneLine(seed: String) async -> String? {
            let parts = PromptBuilder.buildParts(pack: pack,
                                                 history: Array(messages.suffix(4)),
                                                 newUserText: seed,
                                                 moodLine: MoodService.shared.promptLine)
            var params = GenerationParams()
            params.maxTokens = 80
            var raw = ""
            do {
                for try await chunk in engine.generate(parts: parts, params: params) {
                    raw += chunk
                }
            } catch {
                return nil
            }
            let spoken = ThinkFilter.process(raw).spoken
            return spoken.isEmpty ? nil : String(spoken.prefix(120))
        }
        let morning = await oneLine(
            seed: "（明天早上你要主动找他说话。先想好一句早安的话，一句话，像你平时说话的样子。）")
        let evening = await oneLine(
            seed: "（明天晚上你要主动找他说话。先想好一句晚上的话，一句话，像你平时说话的样子。）")
        guard morning != nil || evening != nil else { return }
        reminderService.setPregeneratedLines(morning: morning, evening: evening)
        await reminderService.rescheduleGreetings()
    }

    // MARK: - Sending

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let conversationID = currentConversationID,
              !generatingIDs.contains(conversationID) else { return }
        speechOutput.stop()
        MoodService.shared.noteUserMessage(trimmed)
        UserDefaults.standard.set(Date().timeIntervalSince1970,
                                  forKey: Self.lastOpenedKey)
        setDraft("", for: conversationID)
        let historyBefore = messages
        let userMessage = ChatMessage(role: .iuL, text: trimmed)
        append(userMessage, to: conversationID)
        // Door (0.4.5): refresh the shared state
        // core in the background when it is stale;
        // this turn reads whatever is already here.
        Task { await DoorStateService.shared.syncIfStale() }
        // Chat export (0.4.1) is deterministic: code
        // builds the file from the real history and the
        // model never writes the transcript. The 23:16
        // test routed this through generation and got
        // an invented, truncated transcript instead.
        if CreationTools.isChatExportIntent(trimmed) {
            currentTasks[conversationID] = Task {
                await exportChat(conversationID: conversationID,
                                 userMessageID: userMessage.id)
            }
            return
        }
        currentTasks[conversationID] = Task {
            await reply(to: trimmed, conversationID: conversationID,
                        userMessageID: userMessage.id, history: historyBefore)
        }
    }

    /// Retry a failed turn (usage-logic round): the
    /// failed flag clears and the same user message
    /// is answered again. Only the latest user
    /// message can be retried — earlier failures are
    /// history, not pending sends.
    func retryFailed(messageID: UUID) {
        guard let conversationID = currentConversationID,
              !generatingIDs.contains(conversationID),
              let index = messages.firstIndex(where: { $0.id == messageID }),
              messages[index].role == .iuL, messages[index].isFailed,
              messages[index...].allSatisfy({ $0.role != .mozhi })
        else { return }
        let userText = messages[index].text
        let historyBefore = Array(messages[..<index])
        messages[index].failed = nil
        failedReasons[messageID] = nil
        persistAll()
        speechOutput.stop()
        if CreationTools.isChatExportIntent(userText) {
            currentTasks[conversationID] = Task {
                await exportChat(conversationID: conversationID,
                                 userMessageID: messageID)
            }
            return
        }
        currentTasks[conversationID] = Task {
            await reply(to: userText, conversationID: conversationID,
                        userMessageID: messageID, history: historyBefore)
        }
    }

    /// Marks his message as failed (usage-logic
    /// round): the bubble gains a retry button; the
    /// reason shows beneath it.
    private func markFailed(messageID: UUID, conversationID: UUID,
                            reason: String) {
        failedReasons[messageID] = reason
        if conversationID == currentConversationID,
           let index = messages.firstIndex(where: { $0.id == messageID }) {
            messages[index].failed = true
            persistAll()
        } else {
            var thread = loadMessages(for: conversationID)
            if let index = thread.firstIndex(where: { $0.id == messageID }) {
                thread[index].failed = true
                persist(thread, to: conversationID)
            }
        }
    }

    /// Builds chat-YYYYMMDD-HHmm.md from the real local
    /// history (his request message included) and sends
    /// it as a file card. No model call, no rewrite.
    private func exportChat(conversationID: UUID, userMessageID: UUID) async {
        generatingIDs.insert(conversationID)
        defer {
            generatingIDs.remove(conversationID)
            currentTasks[conversationID] = nil
        }
        let markdown = CreationTools.chatExportMarkdown(
            messages: loadMessages(for: conversationID), exportedAt: Date())
        do {
            let file = try creationTools.writeExport(content: markdown)
            append(ChatMessage(role: .mozhi, text: "打包好了。",
                               filePath: file.relativePath),
                   to: conversationID)
            if openConversationID == conversationID {
                speechOutput.speak("打包好了。")
            }
        } catch {
            markFailed(messageID: userMessageID, conversationID: conversationID,
                       reason: "对话打包没写成：\(error.localizedDescription)")
        }
    }

    /// Stop (usage-logic round): cancels this
    /// thread's task; the engine is only cancelled
    /// when this thread holds it, so stopping here
    /// never kills another thread's reply. Whatever
    /// partial text formed is kept as 未说完.
    func stopGenerating() {
        guard let conversationID = currentConversationID else { return }
        currentTasks[conversationID]?.cancel()
        if activeGenerationID == conversationID {
            activeEngine.cancelGeneration()
            llamaEngine.cancelGeneration()
        }
        speechOutput.stop()
    }

    /// Regenerate (0.4.2, long-press on her reply):
    /// drop her reply and anything after it, then
    /// answer the same user message again.
    func regenerate(messageID: UUID) {
        guard let conversationID = currentConversationID,
              !generatingIDs.contains(conversationID),
              let index = messages.firstIndex(where: {
                  $0.id == messageID && $0.role == .mozhi
              }),
              let userIndex = messages[..<index]
                  .lastIndex(where: { $0.role == .iuL }) else { return }
        let userMessage = messages[userIndex]
        let historyBefore = Array(messages[..<userIndex])
        messages = Array(messages[...userIndex])
        persistAll()
        refreshPreview(for: conversationID)
        speechOutput.stop()
        currentTasks[conversationID] = Task {
            await reply(to: userMessage.text, conversationID: conversationID,
                        userMessageID: userMessage.id, history: historyBefore)
        }
    }

    /// Delete one message (usage-logic round,
    /// long-press menu): removes it from the thread
    /// and persists; the list preview follows.
    func deleteMessage(_ messageID: UUID) {
        guard let conversationID = currentConversationID,
              !generatingIDs.contains(conversationID),
              let index = messages.firstIndex(where: { $0.id == messageID })
        else { return }
        messages.remove(at: index)
        failedReasons[messageID] = nil
        persistAll()
        refreshPreview(for: conversationID)
        searchTextCache[conversationID] = nil
    }

    /// Publishes streaming text with ~30ms merge throttling; the
    /// first non-empty spoken text always lands immediately so
    /// the first token is never delayed by the throttle.
    private func flushStreaming(_ text: String, conversationID: UUID,
                                force: Bool = false) {
        let now = Date()
        let firstVisible = (streamingTexts[conversationID] ?? "").isEmpty
            && !text.isEmpty
        guard force || firstVisible || now.timeIntervalSince(lastStreamFlush) >= 0.03 else { return }
        lastStreamFlush = now
        streamingTexts[conversationID] = text
    }

    private func flushReaction(_ text: String, force: Bool = false) {
        let now = Date()
        let firstVisible = reactionText.isEmpty && !text.isEmpty
        guard force || firstVisible || now.timeIntervalSince(lastReactionFlush) >= 0.03 else { return }
        lastReactionFlush = now
        reactionText = text
    }

    /// One reply turn, bound to its thread
    /// (usage-logic round): `history` is the thread
    /// snapshot before his message, so switching
    /// threads mid-generation cannot cross the
    /// wires — the reply lands in its own thread.
    private func reply(to userText: String, conversationID: UUID,
                       userMessageID: UUID, history: [ChatMessage]) async {
        guard let pack else {
            markFailed(messageID: userMessageID, conversationID: conversationID,
                       reason: "记忆包还没加载好，等一下再点重试。")
            return
        }
        generatingIDs.insert(conversationID)
        streamingTexts[conversationID] = ""
        lastStreamFlush = .distantPast
        defer {
            generatingIDs.remove(conversationID)
            streamingTexts[conversationID] = nil
            currentTasks[conversationID] = nil
            if activeGenerationID == conversationID {
                activeGenerationID = nil
            }
        }

        var engine = await resolveEngine()
        let previousSpoken = history.last(where: { $0.role == .mozhi })?.text ?? ""
        // Short turns — anchor inputs (0.3.1) and non-anchor
        // short inputs like "我？"/"嗯"/"在吗" (0.3.2) —
        // are checked after generation and before display
        // (PC proxy v2.9 order): their replies are short,
        // so the stream is buffered for the turn and only
        // the checked final text is shown.
        let isAnchorTurn = ThinkFilter.anchorToken(userText) != nil
        // Semantic short kinds (0.3.6) run to 9
        // characters ("作到哪儿了", "你是不是烦我了");
        // shortKind is the authority for the strong path.
        let isShortReplyTurn = !isAnchorTurn
            && PromptBuilder.shortKind(for: userText, history: history) != nil
        let isShortTurn = isAnchorTurn || isShortReplyTurn
        let bufferStream = isShortTurn
        // Lead rotation advances every turn, so consecutive
        // identical short inputs ("我？" three times)
        // rotate through distinct openings instead of
        // alternating between two.
        let turnOffset = history.filter { $0.role == .mozhi }.count
        // Self-learned steering for this turn (0.3.7):
        // local rules from his past corrections and her
        // own misses, matched against this input.
        let learnLine = LearnService.shared.learnHint(for: userText,
                                                      history: history)
        // Structured think (0.4.0): code builds the
        // checklist skeleton from the classification;
        // the model fills only the point cell (≤24
        // tokens, same static prefix so KV is reused).
        // The filled checklist steers the reply through
        // the prompt tail; the point check below retries
        // a non-short reply that misses the point. The
        // setting defaults on; off restores 0.3.9.
        let structuredThink = UserDefaults.standard
            .object(forKey: "chat.structuredThink") as? Bool ?? true
        var checklist: PromptBuilder.ThinkChecklist? = nil
        var thinkLine = ""
        if structuredThink {
            var skeleton = PromptBuilder.checklistSkeleton(
                for: userText, history: history,
                previousSpoken: previousSpoken)
            if usingRealModel {
                let parts = PromptBuilder.checklistParts(
                    pack: pack, history: history, userText: userText,
                    skeleton: skeleton,
                    moodLine: MoodService.shared.promptLine)
                var rawPoint = ""
                do {
                    for try await chunk in engine.generate(
                        parts: parts,
                        params: GenerationParams().checklistFill()) {
                        if Task.isCancelled { throw CancellationError() }
                        rawPoint += chunk
                    }
                    skeleton.point = PromptBuilder.parseChecklistPoint(
                        raw: rawPoint, fallback: skeleton.point)
                } catch {
                    if Task.isCancelled { return }
                    // A failed fill keeps the deterministic
                    // point; the reply still runs.
                }
            }
            checklist = skeleton
            thinkLine = PromptBuilder.checklistLine(skeleton)
        }
        // Set when any guard retry fires this turn; the
        // learn layer records unmatched short inputs
        // that needed a retry as misses.
        var guardRetried = false

        func strongMode(offset: Int) -> PromptBuilder.AnchorMode {
            isAnchorTurn ? .shortInputStrong(offset)
                         : .shortReplyStrong(offset)
        }
        func strongFirstParams() -> GenerationParams {
            isAnchorTurn ? GenerationParams().shortInputFirst()
                         : GenerationParams().shortReplyFirst()
        }
        func strongRetryParams() -> GenerationParams {
            isAnchorTurn ? GenerationParams().shortInputRetry()
                         : GenerationParams().shortReplyRetry()
        }
        func deterministicFallback(spoken body: String, offset: Int) -> String {
            isAnchorTurn
                ? ThinkFilter.shortInputFallback(userText: userText, spoken: body)
                : PromptBuilder.shortReplyFallback(userText: userText,
                                                   previousSpoken: previousSpoken,
                                                   offset: offset,
                                                   history: history)
        }

        func generateOnce(anchorMode: PromptBuilder.AnchorMode,
                          params: GenerationParams) async throws
            -> (result: ThinkFilter.Result, truncated: Bool) {
            let parts = PromptBuilder.buildParts(pack: pack,
                                                 history: history,
                                                 newUserText: userText,
                                                 anchorMode: anchorMode,
                                                 moodLine: MoodService.shared.promptLine,
                                                 journalLine: SyncService.shared.recentJournalText(),
                                                 doorLine: DoorStateService.shared.promptInjection(),
                                                 learnLine: learnLine,
                                                 thinkLine: thinkLine,
                                                 previousSpoken: previousSpoken)
            // Strong short-turn prefill: the lead lives in
            // the prompt, so prepend it to the raw output
            // before filtering (the generation only carries
            // the continuation).
            var lead = ""
            if case .shortInputStrong(let offset) = anchorMode {
                lead = PromptBuilder.spokenLead(userText: userText,
                                                previousSpoken: previousSpoken,
                                                offset: offset,
                                                history: history)
            } else if case .shortReplyStrong(let offset) = anchorMode {
                lead = PromptBuilder.shortReplyLead(userText: userText,
                                                    previousSpoken: previousSpoken,
                                                    offset: offset,
                                                    history: history)
            }
            func collect(from active: ChatEngine) async throws -> String {
                activeGenerationID = conversationID
                var collected = lead
                for try await chunk in active.generate(parts: parts, params: params) {
                    if Task.isCancelled { throw CancellationError() }
                    collected += chunk
                    if !bufferStream {
                        let partial = Self.partialSpoken(from: collected)
                        flushStreaming(ThinkFilter.looksLikeThink(partial) ? "" : partial,
                                       conversationID: conversationID)
                    }
                }
                return collected
            }
            var raw = lead
            var streamError: Error?
            do {
                raw = try await collect(from: engine)
            } catch is ServerEngineError where engine is ServerEngine {
                // Server body is the only body now
                // (0.4.5, iuL cut the offline body):
                // a dead server fails the turn loudly
                // with the real reason under his
                // bubble — the local model never
                // answers in the server's place.
                // A mid-stream drop with tokens
                // already flowing never reaches here —
                // ServerEngine returns it as truncated.
                streamError = ServerEngineError.unreachable(
                    "服务器身体没连上，这句没回上。服务器开着的话等一下点重试。")
            } catch {
                streamError = error
            }
            lastMetrics = engine.lastMetrics
            // Partial preservation (0.4.1): a stream error
            // or a budget exit keeps whatever speakable
            // text already formed, marked truncated so
            // the message lands as 未说完 with a 接着说
            // continuation — the 23:16 long generation
            // vanished whole at truncation. Only an
            // error with nothing generated rethrows.
            if let streamError {
                let generatedAnything = raw.count > lead.count
                if generatedAnything {
                    let partial = ThinkFilter.partialProcess(raw,
                                                             userText: userText)
                    if !partial.spoken.isEmpty {
                        return (partial, true)
                    }
                }
                throw streamError
            }
            if engine.lastMetrics?.truncated == true {
                return (ThinkFilter.partialProcess(raw, userText: userText), true)
            }
            return (ThinkFilter.process(raw,
                                        userText: userText,
                                        previousSpoken: previousSpoken), false)
        }

        var spoken = ""
        // True when the adopted reply came from a
        // generation that stopped mid-reply (0.4.1):
        // the message lands as 未说完 with 接着说.
        var adoptedTruncated = false
        do {
            // Short turns start with the strong prefill:
            // think pre-closed, catching/contentful lead
            // prefilled (anchor 160 tokens, short-reply
            // 200) — the first attempt lands by
            // construction, so no retry ladder is paid.
            // Normal turns pre-close think too (0.3.5):
            // the anchor sentence inside the closed
            // think carries the direction, generation
            // starts at the first visible token, and
            // streaming shows it immediately.
            var (result, resultTruncated) = isShortTurn
                ? try await generateOnce(anchorMode: strongMode(offset: turnOffset),
                                         params: strongFirstParams())
                : try await generateOnce(anchorMode: .standard,
                                         params: GenerationParams())
            // Generic failures (leak / empty): one retry
            // with the strong anchor, then the fallback —
            // never a second paid generation (0.3.1).
            if result.failure == .generic, !Task.isCancelled {
                guardRetried = true
                (result, resultTruncated) = try await generateOnce(
                    anchorMode: isShortTurn ? strongMode(offset: turnOffset + 1)
                                            : .genericRetry(2),
                    params: isShortTurn ? strongRetryParams()
                                        : GenerationParams().escalated(level: 1))
            }
            if result.failure == .shortInput, !Task.isCancelled {
                guardRetried = true
                // One retry with the next rotated lead,
                // then the deterministic fallback over the
                // best usable body seen (anchor: token-
                // catching prefix; short-reply: contentful
                // lead + concrete follow-up).
                var fallbackSource = result.spoken
                let (retried, retriedTruncated) = try await generateOnce(
                    anchorMode: strongMode(offset: turnOffset + 1),
                    params: strongRetryParams())
                if retried.failure == .none {
                    spoken = retried.spoken
                    adoptedTruncated = retriedTruncated
                } else {
                    if !retried.spoken.isEmpty { fallbackSource = retried.spoken }
                    spoken = deterministicFallback(spoken: fallbackSource,
                                                   offset: turnOffset + 2)
                }
            } else if result.failure == .none {
                spoken = result.spoken
                adoptedTruncated = resultTruncated
            } else if Task.isCancelled, !result.spoken.isEmpty {
                // Stopped with a partial that missed the
                // anchor check: keep the partial body
                // under the deterministic catching lead.
                spoken = deterministicFallback(spoken: result.spoken,
                                               offset: turnOffset + 2)
                adoptedTruncated = true
            }
            if spoken.isEmpty, !Task.isCancelled {
                spoken = isShortTurn
                    ? deterministicFallback(spoken: "", offset: turnOffset + 2)
                    : ThinkFilter.fallback
                adoptedTruncated = false
            }
            // Cross-turn dedupe (proxy v2.7), after the
            // short-turn checks: same 12-char opening as
            // the previous reply (or, on short turns, two
            // thin templates in a row) gets one retry; the
            // retry is adopted only when it opens
            // differently and still passes every check.
            // Short turns retry through the strong prefill
            // with the next rotated lead, so the retry
            // opens differently by construction.
            if !Task.isCancelled,
               ThinkFilter.dedupeFails(spoken: spoken,
                                       previousSpoken: previousSpoken,
                                       userText: userText) {
                guardRetried = true
                let (retried, retriedTruncated) = try await generateOnce(
                    anchorMode: isShortTurn ? strongMode(offset: turnOffset + 1)
                                            : .dedupe,
                    params: isShortTurn ? strongRetryParams()
                                        : GenerationParams().dedupeRetry())
                if retried.failure == .none,
                   !ThinkFilter.dedupeFails(spoken: retried.spoken,
                                            previousSpoken: previousSpoken,
                                            userText: userText) {
                    spoken = retried.spoken
                    adoptedTruncated = retriedTruncated
                }
            }
            // Point check (0.4.0): a non-short reply that
            // never touches the checklist point answered
            // past him. One retry with the escalated
            // anchor; adopted only when it passes every
            // guard and catches the point. Short turns
            // skip it — the strong prefill and the
            // anchor/thin guards already cover them.
            // Comprehension turns (0.4.2) run the point
            // check even though they are short: the
            // point is his claim, and a reply that never
            // restates it ("懂了" + topic jump) must
            // retry.
            let isComprehensionTurn = PromptBuilder.isComprehensionAsk(userText)
            if let checklist, (!isShortTurn || isComprehensionTurn),
               !Task.isCancelled,
               ThinkFilter.pointCheckFails(
                   spoken: spoken,
                   keywords: PromptBuilder.pointKeywords(checklist,
                                                         userText: userText),
                   point: checklist.point) {
                guardRetried = true
                let (retried, retriedTruncated) = try await generateOnce(
                    anchorMode: .genericRetry(1),
                    params: GenerationParams().escalated(level: 1))
                if retried.failure == .none,
                   !ThinkFilter.pointCheckFails(
                       spoken: retried.spoken,
                       keywords: PromptBuilder.pointKeywords(checklist,
                                                             userText: userText),
                       point: checklist.point),
                   !ThinkFilter.dedupeFails(spoken: retried.spoken,
                                            previousSpoken: previousSpoken,
                                            userText: userText) {
                    spoken = retried.spoken
                    adoptedTruncated = retriedTruncated
                }
            }
            // Fabricated-dialogue guard (0.4.1): quoted
            // dialogue the real history does not contain
            // is an invented transcript (examples or
            // cloud dialogue recited as if real). One
            // retry; still fabricated, she says plainly
            // there is no such record instead.
            let historyTexts = history.map(\.text) + [userText]
            if !Task.isCancelled,
               ThinkFilter.fabricatedDialogueFails(spoken: spoken,
                                                   historyTexts: historyTexts) {
                guardRetried = true
                let (retried, retriedTruncated) = try await generateOnce(
                    anchorMode: .genericRetry(1),
                    params: GenerationParams().escalated(level: 1))
                if retried.failure == .none,
                   !ThinkFilter.fabricatedDialogueFails(
                       spoken: retried.spoken,
                       historyTexts: historyTexts) {
                    spoken = retried.spoken
                    adoptedTruncated = retriedTruncated
                } else {
                    spoken = "我这儿没有那段的真实记录，不能编给你。刚才的对话我可以直接打包成文件发你，你说一声就行。"
                    adoptedTruncated = false
                }
            }
            // Fabricated-quote guard (0.4.2): a quote
            // attributed to him must exist in his last
            // five messages. One retry; still inventing
            // his words, she owns the mix-up plainly
            // instead of putting words in his mouth.
            let recentUserTexts = history.filter { $0.role == .iuL }
                .suffix(5).map(\.text) + [userText]
            if !Task.isCancelled,
               ThinkFilter.fabricatedQuoteFails(spoken: spoken,
                                                recentUserTexts: recentUserTexts) {
                guardRetried = true
                let (retried, retriedTruncated) = try await generateOnce(
                    anchorMode: .genericRetry(1),
                    params: GenerationParams().escalated(level: 1))
                if retried.failure == .none,
                   !ThinkFilter.fabricatedQuoteFails(
                       spoken: retried.spoken,
                       recentUserTexts: recentUserTexts) {
                    spoken = retried.spoken
                    adoptedTruncated = retriedTruncated
                } else {
                    spoken = "我把你说的话记混了，刚才那句不算。你再说一遍，我这次听准。"
                    adoptedTruncated = false
                }
            }
        } catch {
            if Task.isCancelled { return }
            // A hard failure marks his message failed
            // with a retry button (usage-logic round)
            // instead of leaving a dead system line.
            markFailed(messageID: userMessageID, conversationID: conversationID,
                       reason: "这句没回上：\(error.localizedDescription)")
            return
        }
        // Stopped mid-reply (0.4.1): whatever partial
        // text formed is delivered as 未说完 instead of
        // vanishing with the stream.
        let brainNote: String? = nil
        if Task.isCancelled {
            if !spoken.isEmpty {
                await deliver(spoken, userText: userText, unfinished: true,
                              brainNote: brainNote, conversationID: conversationID)
            }
            return
        }
        await deliver(spoken, userText: userText, unfinished: adoptedTruncated,
                      brainNote: brainNote, conversationID: conversationID)
        // Door (0.4.5): worth-keeping moments append
        // to the shared state core so the cloud and
        // server bodies wake up knowing them too.
        DoorStateService.shared.recordTurn(userText: userText, replyText: spoken)
        // Worth-remembering moments go to the sync journal;
        // the cloud 莫栀 adjudicates them into long-term
        // memory (the phone never edits it directly).
        SyncService.shared.maybeRecord(userText: userText, replyText: spoken)
        // Self-learning (0.3.7): corrections, misses and
        // his recurring phrases are collected on the
        // phone; repeated patterns become local rules
        // that steer the next matching turn at once.
        LearnService.shared.observeTurn(userText: userText,
                                        history: history,
                                        previousSpoken: previousSpoken,
                                        finalReply: spoken,
                                        guardRetried: guardRetried)
    }

    /// Appends her reply, extracts tool blocks (files into
    /// confirmed creations, reminders into confirmed schedules,
    /// searches into cited results, songs into playback), then
    /// speaks the text part.
    private func deliver(_ text: String, userText: String = "",
                         unfinished: Bool = false,
                         brainNote: String? = nil,
                         conversationID: UUID) async {
        let (afterFiles, fileBlocks) = CreationTools.extractFileBlocks(from: text)
        let (afterReminders, reminderBlocks) =
            ReminderService.extractReminderBlocks(from: afterFiles)
        let (afterSearch, searchQueries) =
            WebSearchTool.extractSearchBlocks(from: afterReminders)
        let (afterCover, coverTitles) =
            CoverService.extractCoverBlocks(from: afterSearch)
        let (cleaned, songTitles) = SongLibrary.extractSongBlocks(from: afterCover)

        let hasTools = !fileBlocks.isEmpty || !reminderBlocks.isEmpty
            || !searchQueries.isEmpty || !songTitles.isEmpty || !coverTitles.isEmpty
        let spokenText = cleaned.isEmpty && hasTools ? "好，看下面。" : cleaned
        append(ChatMessage(role: .mozhi, text: spokenText,
                           unfinished: unfinished ? true : nil,
                           brainNote: brainNote),
               to: conversationID)
        // Her emoji reaction (0.4.6): when her reply
        // itself carries one of the tray emojis, it
        // also lands as her reaction on his message —
        // her words stay the source, nothing invented.
        if !userText.isEmpty,
           let emoji = ReactionStore.trayEmojis.first(where: { spokenText.contains($0) }) {
            let thread = conversationID == currentConversationID
                ? messages : loadMessages(for: conversationID)
            if let hisMessage = thread.last(where: { $0.role == .iuL }) {
                ReactionStore.shared.setReaction(emoji, by: .mozhi,
                                                 on: hisMessage.id)
            }
        }
        if openConversationID == conversationID {
            speechOutput.speak(spokenText)
        }

        for block in fileBlocks {
            if let file = await creationTools.requestCreate(name: block.name, content: block.content) {
                append(ChatMessage(role: .mozhi,
                                   text: "给你写好了：\(file.name)",
                                   filePath: file.relativePath), to: conversationID)
            } else {
                append(ChatMessage(role: .system, text: "文件「\(block.name)」没写入（你没点头）。"), to: conversationID)
            }
        }
        for block in reminderBlocks {
            if let reminder = await reminderService.requestReminder(
                text: block.text, fireDate: block.fireDate) {
                append(ChatMessage(role: .mozhi,
                                   text: "提醒设上了：\(reminder.fireDate.formatted(date: .abbreviated, time: .shortened))「\(reminder.text)」"), to: conversationID)
            } else {
                append(ChatMessage(role: .system, text: "提醒「\(block.text)」没设上（你没点头）。"), to: conversationID)
            }
        }
        // Deterministic reminder shortcut (0.3.1): when he
        // asked for a reminder in plain words and her reply
        // carried no remind block (the 4B often misses the
        // exact format), parse his words directly so the
        // execution does not depend on block formatting.
        // Still goes through his confirmation, same as hers.
        if reminderBlocks.isEmpty,
           let shortcut = ReminderService.parseShortcut(userText) {
            if let reminder = await reminderService.requestReminder(
                text: shortcut.text, fireDate: shortcut.fireDate) {
                append(ChatMessage(role: .mozhi,
                                   text: "提醒设上了：\(reminder.fireDate.formatted(date: .abbreviated, time: .shortened))「\(reminder.text)」"), to: conversationID)
            } else {
                append(ChatMessage(role: .system, text: "提醒「\(shortcut.text)」没设上（你没点头）。"), to: conversationID)
            }
        }
        for query in searchQueries {
            let results = await searchTool.search(query: query)
            if let error = searchTool.lastSearchError {
                append(ChatMessage(role: .system, text: error), to: conversationID)
            } else {
                append(ChatMessage(role: .mozhi,
                                   text: WebSearchTool.citationText(query: query, results: results)), to: conversationID)
            }
        }
        for title in coverTitles {
            append(ChatMessage(role: .mozhi,
                               text: title.isEmpty
                                   ? "好，我来翻唱。在翻唱页选好歌，点开始就行。"
                                   : "好，我来翻唱《\(title)》。在翻唱页选好歌，点开始就行。"), to: conversationID)
            coverService.coverRequestTitle = title
        }
        for title in songTitles {
            if let song = songLibrary.findSong(named: title) {
                append(ChatMessage(role: .mozhi, text: "给你唱《\(song.title)》。"), to: conversationID)
                songLibrary.play(song)
                songLibrary.playerRequest = song
            } else {
                append(ChatMessage(role: .system,
                                   text: "还没有能唱的歌。歌在电脑上生成好同步过来，我就能唱了。"), to: conversationID)
            }
        }
    }

    // MARK: - Continue an unfinished reply (0.4.1)

    /// "接着说" on a 未说完 message: generation resumes
    /// anchored on the partial's tail and the
    /// continuation is appended to the same message.
    /// If it truncates again the message stays 未说完.
    func continueUnfinished(messageID: UUID) {
        guard let conversationID = currentConversationID,
              !generatingIDs.contains(conversationID),
              messages.contains(where: { $0.id == messageID && $0.isUnfinished })
        else { return }
        speechOutput.stop()
        currentTasks[conversationID] = Task {
            await continueReply(messageID: messageID, conversationID: conversationID)
        }
    }

    private func continueReply(messageID: UUID, conversationID: UUID) async {
        let snapshot = loadMessages(for: conversationID)
        guard let pack,
              let index = snapshot.firstIndex(where: { $0.id == messageID })
        else { return }
        generatingIDs.insert(conversationID)
        streamingTexts[conversationID] = ""
        lastStreamFlush = .distantPast
        defer {
            generatingIDs.remove(conversationID)
            streamingTexts[conversationID] = nil
            currentTasks[conversationID] = nil
            if activeGenerationID == conversationID {
                activeGenerationID = nil
            }
        }
        var engine = await resolveEngine()
        let original = snapshot[index].text
        let tail = String(original.suffix(40))
        let seed = "（你上一条话没说完，接着说下去，不要重复已经说过的部分，也不要重新开头。上一条的结尾是：「\(tail)」）"
        let parts = PromptBuilder.buildParts(pack: pack,
                                             history: Array(snapshot[..<index]),
                                             newUserText: seed,
                                             moodLine: MoodService.shared.promptLine)
        var raw = ""
        var truncated = false
        func collectContinuation(from active: ChatEngine) async throws -> String {
            activeGenerationID = conversationID
            var collected = ""
            for try await chunk in active.generate(parts: parts,
                                                   params: GenerationParams()) {
                if Task.isCancelled { throw CancellationError() }
                collected += chunk
                let partial = Self.partialSpoken(from: collected)
                flushStreaming(ThinkFilter.looksLikeThink(partial) ? "" : partial,
                               conversationID: conversationID)
            }
            return collected
        }
        do {
            raw = try await collectContinuation(from: engine)
            truncated = engine.lastMetrics?.truncated == true
        } catch is ServerEngineError where engine is ServerEngine {
            // Server body unreachable: the message
            // stays 未说完 and 接着说 can retry once
            // the server is back (0.4.5 — no local
            // stand-in).
            return
        } catch {
            // Stream error or stop: keep whatever formed.
            truncated = true
            if raw.isEmpty { return }
        }
        lastMetrics = engine.lastMetrics
        let result = truncated
            ? ThinkFilter.partialProcess(raw)
            : ThinkFilter.process(raw)
        var continuation = result.spoken
        // The model sometimes re-says the tail it was
        // anchored on; drop the overlap so the joined
        // message does not stutter.
        continuation = Self.dropOverlap(original: original,
                                        continuation: continuation)
        guard !continuation.isEmpty else { return }
        updateMessage(id: messageID,
                      text: original + continuation,
                      unfinished: truncated,
                      conversationID: conversationID)
        if openConversationID == conversationID {
            speechOutput.speak(continuation)
        }
    }

    /// Drops a continuation prefix that repeats the
    /// original's suffix (longest overlap ≥4 chars,
    /// capped at 40).
    static func dropOverlap(original: String, continuation: String) -> String {
        let originalChars = Array(original)
        let continuationChars = Array(continuation)
        let maxOverlap = min(originalChars.count, continuationChars.count, 40)
        guard maxOverlap >= 4 else { return continuation }
        for length in stride(from: maxOverlap, through: 4, by: -1) {
            if Array(originalChars.suffix(length)) == Array(continuationChars.prefix(length)) {
                return String(continuationChars.dropFirst(length))
            }
        }
        return continuation
    }

    /// Rewrites one message in place (continuation
    /// appends to it) in its own thread and persists.
    private func updateMessage(id: UUID, text: String, unfinished: Bool,
                               conversationID: UUID) {
        if conversationID == currentConversationID {
            guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
            messages[index].text = text
            messages[index].unfinished = unfinished ? true : nil
            persistAll()
        } else {
            var thread = loadMessages(for: conversationID)
            guard let index = thread.firstIndex(where: { $0.id == id }) else { return }
            thread[index].text = text
            thread[index].unfinished = unfinished ? true : nil
            persist(thread, to: conversationID)
        }
        refreshPreview(for: conversationID)
        searchTextCache[conversationID] = nil
    }

    private func persistAll() {
        guard let id = currentConversationID else { return }
        persist(messages, to: id)
    }

    private func persist(_ thread: [ChatMessage], to conversationID: UUID) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let lines = thread.compactMap { message -> String? in
            guard let data = try? encoder.encode(message) else { return nil }
            return String(data: data, encoding: .utf8)
        }
        try? (lines.joined(separator: "\n") + "\n")
            .write(to: conversationURL(conversationID),
                   atomically: true, encoding: .utf8)
    }

    /// Loads one thread's messages from its JSONL
    /// file (the current thread reads from memory).
    func loadMessages(for conversationID: UUID) -> [ChatMessage] {
        if conversationID == currentConversationID { return messages }
        guard let text = try? String(contentsOf: conversationURL(conversationID),
                                     encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return text.split(separator: "\n").compactMap {
            try? decoder.decode(ChatMessage.self, from: Data($0.utf8))
        }
    }

    // MARK: - Photo from iuL (vision path)

    /// iuL sent a photo: it lands in chat, then she responds
    /// through the vision service. While the vision model is
    /// not imported the placeholder answers honestly; when the
    /// mtmd engine lands, its description feeds a real reply.
    func sendImage(_ image: UIImage, caption: String) {
        guard let conversationID = currentConversationID,
              !generatingIDs.contains(conversationID) else { return }
        speechOutput.stop()
        setDraft("", for: conversationID)
        let path = VisionService.saveChatImage(image)
        append(ChatMessage(role: .iuL,
                           text: caption.isEmpty ? "给你看张图" : caption,
                           imagePath: path),
               to: conversationID)
        currentTasks[conversationID] = Task {
            generatingIDs.insert(conversationID)
            defer {
                generatingIDs.remove(conversationID)
                currentTasks[conversationID] = nil
            }
            let description = await visionService.describe(
                image: image, prompt: caption)
            append(ChatMessage(role: .mozhi, text: description),
                   to: conversationID)
            if openConversationID == conversationID {
                speechOutput.speak(description)
            }
        }
    }

    /// iuL attached a file (usage-logic round): it is
    /// copied into Documents/Attachments, lands as a
    /// file card on his message, and she replies with
    /// the file's text (for readable text files) in
    /// context. Binary files she names honestly.
    func sendFile(url: URL, caption: String) {
        guard let conversationID = currentConversationID,
              !generatingIDs.contains(conversationID) else { return }
        speechOutput.stop()
        setDraft("", for: conversationID)
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let dir = documentsURL.appendingPathComponent("Attachments")
        try? FileManager.default.createDirectory(at: dir,
                                                 withIntermediateDirectories: true)
        let name = url.lastPathComponent
        let destination = dir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: destination)
        guard (try? FileManager.default.copyItem(at: url, to: destination)) != nil
        else {
            appendSystemNotice("这个文件没复制进来，换个文件再试。")
            return
        }
        let relativePath = "Attachments/\(name)"
        let historyBefore = messages
        let userMessage = ChatMessage(
            role: .iuL,
            text: caption.isEmpty ? "给你个文件：\(name)" : caption,
            filePath: relativePath)
        append(userMessage, to: conversationID)
        var contextText = userMessage.text
        let textExtensions: Set<String> = ["txt", "md", "json", "csv", "log"]
        if textExtensions.contains(url.pathExtension.lowercased()),
           let content = try? String(contentsOf: destination, encoding: .utf8) {
            contextText += "\n（文件内容节选）\n" + String(content.prefix(2000))
        } else {
            contextText += "\n（这个文件是二进制格式，你看不了内容，就文件名和他的话接。）"
        }
        currentTasks[conversationID] = Task {
            await reply(to: contextText, conversationID: conversationID,
                        userMessageID: userMessage.id, history: historyBefore)
        }
    }

    // MARK: - Proactive contact (notification taps)

    /// The thread proactive lines belong to: the
    /// most recently active one (usage-logic round).
    var proactiveConversationID: UUID? {
        conversations.max { $0.updatedAt < $1.updatedAt }?.id
    }

    /// iuL tapped a greeting/reminder notification: she speaks
    /// first in her most recent thread, in her own words,
    /// and the caller navigates there (usage-logic
    /// round: proactive messages are ordinary messages
    /// in their thread, unread until opened). Returns
    /// the thread to open.
    @discardableResult
    func handleNotificationTap(_ tap: NotificationTap) -> UUID? {
        guard let target = proactiveConversationID else { return nil }
        let line: String
        switch tap {
        case .morningGreeting(let greeting):
            line = greeting.isEmpty
                ? "早，宝宝。醒了没。昨晚我做了个梦，醒来第一件事就是想找你说话。今天有什么安排，跟我说说。"
                : greeting
        case .eveningGreeting(let greeting):
            line = greeting.isEmpty
                ? "晚上了，宝宝。今天过得怎么样，累不累。过来陪我说说话，不用急着回。"
                : greeting
        case .reminder(let text):
            line = "宝宝，提醒你：\(text)。别忘了。"
        }
        append(ChatMessage(role: .mozhi, text: line), to: target)
        speechOutput.speak(line)
        // Fresh lines for the next round of greetings.
        Task {
            let engine = await resolveEngine()
            if usingRealModel {
                await pregenerateGreetings(engine: engine)
            }
        }
        return target
    }

    // MARK: - Co-browsing bubble reaction (speed layer)

    /// Streams a short bubble reaction to the current page into
    /// `reactionText`. The browser layer passes plain strings
    /// (title / page text / captions / transcript) so it never
    /// depends on browser types. A new reaction cancels the
    /// previous one; reactions never enter chat history. With
    /// `speakAloud` the finished reaction is read out through
    /// SpeechOutputService (still gated by its master switch).
    func react(pageTitle: String, pageText: String, captions: String, transcript: String,
               userNote: String = "", frameNote: String = "", speakAloud: Bool = false) {
        guard let pack else { return }
        // Cancel only the previous reaction; the engine queue is
        // serial, so a chat generation in flight finishes first
        // and is never killed by a bubble reaction.
        reactionTask?.cancel()
        reactionTask = Task {
            isReacting = true
            reactionText = ""
            lastReactionFlush = .distantPast
            defer { isReacting = false }

            let engine = await resolveEngine()
            let context = PromptBuilder.ReactionContext(pageTitle: pageTitle,
                                                        pageText: pageText,
                                                        captions: captions,
                                                        transcript: transcript,
                                                        userNote: userNote,
                                                        frameNote: frameNote)
            let parts = PromptBuilder.buildReactionParts(
                pack: pack, context: context,
                moodLine: MoodService.shared.reactionPromptLine)
            let params = GenerationParams.reaction(tier: SpeedTier.current)
            var raw = ""
            do {
                for try await chunk in engine.generate(parts: parts, params: params) {
                    if Task.isCancelled { return }
                    raw += chunk
                    // Reaction prefill pre-closes the think block,
                    // so raw output is spoken text directly; only
                    // fall back to think-splitting if the model
                    // emits its own think tags anyway.
                    let partial = raw.contains("</think>")
                        ? Self.partialSpoken(from: raw)
                        : raw.replacingOccurrences(of: "<think>", with: "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    flushReaction(ThinkFilter.looksLikeThink(partial) ? "" : partial)
                }
            } catch {
                if Task.isCancelled { return }
                flushReaction("这页我没看清，再刷一下。", force: true)
                return
            }
            if Task.isCancelled { return }
            lastMetrics = engine.lastMetrics
            let spoken = ThinkFilter.process(raw).spoken
            let finalText = spoken.isEmpty ? "嗯，我在看呢。" : spoken
            flushReaction(finalText, force: true)
            MoodService.shared.noteReaction(
                finalText: finalText,
                contextText: pageTitle + captions + transcript)
            if speakAloud {
                speechOutput.speak(finalText)
            }
        }
    }

    func stopReaction() {
        reactionTask?.cancel()
        llamaEngine.cancelGeneration()
    }

    /// Spoken-so-far from a partial raw stream. Every
    /// anchor mode pre-closes think since 0.3.5, so
    /// raw output is spoken text from the first token;
    /// `ThinkFilter.visibleText` still hides any think
    /// segment the model emits anyway, so streaming
    /// shows the first visible token immediately
    /// instead of waiting for a `</think>` that the
    /// pre-closed prompt never generates.
    static func partialSpoken(from raw: String) -> String {
        ThinkFilter.visibleText(from: raw, startsInsideThink: false)
    }

    /// The turn's engine (0.4.5): the server body
    /// is the default and only chat body. When the
    /// server source is selected the turn runs on
    /// ServerEngine even before the key is filled —
    /// the failure then says exactly that instead of
    /// silently answering from somewhere else. The
    /// local path remains only when iuL explicitly
    /// picks 本地 in Settings.
    private func resolveEngine() async -> ChatEngine {
        if ServerBrainService.shared.source == .server {
            let server = ServerEngine(
                config: ServerBrainService.shared.config)
            usingRealModel = true
            activeEngine = server
            return server
        }
        return await resolveLocalEngine()
    }

    /// Real engine when a model is imported and loads; otherwise
    /// the stub, with a one-time honest notice.
    private func resolveLocalEngine() async -> ChatEngine {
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
        guard !isDrawing, let conversationID = currentConversationID else { return }
        let subject = prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "白色重瓣栀子花，玻璃瓶，木桌，雪窗"
            : prompt
        isDrawing = true
        Task {
            defer { isDrawing = false }
            do {
                let result = try await drawEngine.generate(params: DrawParams.auto(prompt: subject))
                append(ChatMessage(role: .mozhi, text: result.note, imagePath: result.imagePath),
                       to: conversationID)
                if openConversationID == conversationID {
                    speechOutput.speak(result.note)
                }
            } catch {
                append(ChatMessage(role: .system, text: error.localizedDescription),
                       to: conversationID)
            }
        }
    }

    /// Draw page "send to chat" lands here.
    func addDrawnImage(_ result: DrawResult, caption: String) {
        append(ChatMessage(role: .mozhi, text: caption, imagePath: result.imagePath))
    }

    /// GIF page "发到对话" lands here: the finished GIF appears in
    /// chat as an animated image card (path is Documents-relative,
    /// e.g. "GIFs/mozhi-….gif").
    func addGIF(path: String) {
        append(ChatMessage(role: .mozhi, text: "GIF 做好了，你看。", imagePath: path))
    }

    /// Cover page "发到对话" lands here: the finished cover
    /// appears in chat as a playable audio card.
    func addCoverResult(_ song: Song) {
        append(ChatMessage(role: .mozhi,
                           text: "唱好了，你听听。",
                           audioPath: "Songs/\(song.name)"))
        speechOutput.speak("唱好了，你听听。")
    }

    // MARK: - Conversations (0.4.2)

    private var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private var conversationsDir: URL {
        documentsURL.appendingPathComponent("conversations")
    }

    private var conversationIndexURL: URL {
        documentsURL.appendingPathComponent("conversations.json")
    }

    private func conversationURL(_ id: UUID) -> URL {
        conversationsDir.appendingPathComponent("\(id.uuidString).jsonl")
    }

    private var historyURL: URL {
        if let id = currentConversationID { return conversationURL(id) }
        return documentsURL.appendingPathComponent("chat-history.jsonl")
    }

    /// Loads the thread index and the current thread.
    /// Pre-0.4.2 installs have one chat-history.jsonl:
    /// it becomes the first thread, file moved, nothing
    /// lost.
    private func loadConversations() {
        let fm = FileManager.default
        try? fm.createDirectory(at: conversationsDir,
                                withIntermediateDirectories: true)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: conversationIndexURL),
           let decoded = try? decoder.decode([Conversation].self, from: data),
           !decoded.isEmpty {
            conversations = decoded
            sortConversations()
        } else {
            var first = Conversation()
            let legacy = documentsURL.appendingPathComponent("chat-history.jsonl")
            if fm.fileExists(atPath: legacy.path) {
                try? fm.moveItem(at: legacy, to: conversationURL(first.id))
                first.updatedAt = Date()
            }
            conversations = [first]
            saveConversationIndex()
        }
        let savedID = UserDefaults.standard.string(forKey: "chat.currentConversationID")
            .flatMap(UUID.init(uuidString:))
        let current = conversations.first { $0.id == savedID } ?? conversations[0]
        currentConversationID = current.id
        loadHistory()
    }

    private func saveConversationIndex() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(conversations) {
            try? data.write(to: conversationIndexURL, options: .atomic)
        }
    }

    /// List order (usage-logic round): pinned first,
    /// then most recent activity.
    private func sortConversations() {
        conversations.sort {
            if $0.isPinned != $1.isPinned { return $0.isPinned }
            return $0.updatedAt > $1.updatedAt
        }
    }

    /// Index bookkeeping after a non-system message
    /// lands in a thread: recency, preview, automatic
    /// title from his first message, unread when the
    /// thread is not open.
    private func noteAppended(_ message: ChatMessage, to conversationID: UUID) {
        guard message.role != .system,
              let index = conversations.firstIndex(where: { $0.id == conversationID })
        else { return }
        conversations[index].updatedAt = message.createdAt
        conversations[index].lastPreview = Conversation.previewText(for: message)
        if conversations[index].titleIsCustom != true,
           conversations[index].title == "和莫栀",
           message.role == .iuL {
            conversations[index].title =
                Conversation.generatedTitle(fromFirstUserText: message.text)
        }
        if message.role == .mozhi, openConversationID != conversationID {
            conversations[index].unreadCount = conversations[index].unread + 1
        }
        sortConversations()
        saveConversationIndex()
    }

    /// Recomputes a thread's list preview from its
    /// last non-system message (after deletes and
    /// regenerations).
    private func refreshPreview(for conversationID: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID })
        else { return }
        let thread = loadMessages(for: conversationID)
        conversations[index].lastPreview = thread
            .last(where: { $0.role != .system })
            .map { Conversation.previewText(for: $0) }
        saveConversationIndex()
    }

    /// Gives a thread its automatic title once its
    /// history is loaded (migrated threads included).
    private func refreshTitleIfNeeded(for conversationID: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }),
              conversations[index].titleIsCustom != true,
              conversations[index].title == "和莫栀",
              let firstUser = loadMessages(for: conversationID)
                  .first(where: { $0.role == .iuL })
        else { return }
        conversations[index].title =
            Conversation.generatedTitle(fromFirstUserText: firstUser.text)
        saveConversationIndex()
    }

    func newConversation() {
        let conversation = Conversation()
        conversations.insert(conversation, at: 0)
        currentConversationID = conversation.id
        UserDefaults.standard.set(conversation.id.uuidString,
                                  forKey: "chat.currentConversationID")
        messages = []
        sortConversations()
        saveConversationIndex()
        if let pack {
            append(ChatMessage(role: .mozhi,
                               text: "宝宝，新开一页。记忆包 v\(pack.packVersion) 在这儿，想聊什么？"),
                   to: conversation.id)
        }
    }

    /// Switching threads is always allowed
    /// (usage-logic round): a generation in flight
    /// keeps running into its own thread.
    func switchConversation(_ id: UUID) {
        guard conversations.contains(where: { $0.id == id }) else { return }
        if id != currentConversationID {
            currentConversationID = id
            UserDefaults.standard.set(id.uuidString,
                                      forKey: "chat.currentConversationID")
            loadHistory()
        }
        refreshTitleIfNeeded(for: id)
    }

    /// ChatView reports itself on screen: her
    /// messages stop counting unread there, and the
    /// thread's unread clears (usage-logic round).
    func setOpenConversation(_ id: UUID?) {
        openConversationID = id
        if let id { markRead(id) }
    }

    func markRead(_ id: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == id }),
              conversations[index].unread > 0 else { return }
        conversations[index].unreadCount = 0
        saveConversationIndex()
    }

    /// Rename (usage-logic round, long-press):
    /// empty input restores the automatic title.
    func renameConversation(_ id: UUID, title: String) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            conversations[index].titleIsCustom = false
            conversations[index].title = "和莫栀"
            saveConversationIndex()
            refreshTitleIfNeeded(for: id)
        } else {
            conversations[index].title = String(trimmed.prefix(30))
            conversations[index].titleIsCustom = true
            saveConversationIndex()
        }
    }

    func togglePin(_ id: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].pinned = !conversations[index].isPinned
        sortConversations()
        saveConversationIndex()
    }

    /// Archive / unarchive (0.4.6, Muse ••• menu):
    /// archived threads leave the main list; the
    /// side menu's 已归档 row brings them back.
    func setArchived(_ id: UUID, archived: Bool) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].archived = archived
        saveConversationIndex()
    }

    /// List search (usage-logic round): title,
    /// preview, or any message text, case-insensitive.
    func searchConversations(_ query: String) -> [Conversation] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !needle.isEmpty else { return conversations }
        return conversations.filter { conversation in
            if conversation.title.lowercased().contains(needle) { return true }
            if (conversation.lastPreview ?? "").lowercased().contains(needle) {
                return true
            }
            return messageTexts(for: conversation.id)
                .contains { $0.lowercased().contains(needle) }
        }
    }

    private func messageTexts(for conversationID: UUID) -> [String] {
        if let cached = searchTextCache[conversationID] { return cached }
        let texts = loadMessages(for: conversationID).map(\.text)
        searchTextCache[conversationID] = texts
        return texts
    }

    /// Clear the current thread's messages
    /// (Settings, behind a confirmation): the
    /// thread itself, its pin, and its draft stay.
    func clearCurrentConversation() {
        guard let id = currentConversationID,
              !generatingIDs.contains(id) else { return }
        messages = []
        persistAll()
        searchTextCache[id] = nil
        if let index = conversations.firstIndex(where: { $0.id == id }) {
            conversations[index].lastPreview = nil
            conversations[index].unreadCount = 0
            if conversations[index].titleIsCustom != true {
                conversations[index].title = "和莫栀"
            }
            saveConversationIndex()
        }
    }

    func deleteConversation(_ id: UUID) {
        currentTasks[id]?.cancel()
        currentTasks[id] = nil
        generatingIDs.remove(id)
        streamingTexts[id] = nil
        searchTextCache[id] = nil
        drafts[id] = nil
        saveDrafts()
        try? FileManager.default.removeItem(at: conversationURL(id))
        conversations.removeAll { $0.id == id }
        if conversations.isEmpty {
            let fresh = Conversation()
            conversations = [fresh]
            currentConversationID = fresh.id
            messages = []
        } else if currentConversationID == id {
            currentConversationID = conversations[0].id
            loadHistory()
        }
        if let current = currentConversationID {
            UserDefaults.standard.set(current.uuidString,
                                      forKey: "chat.currentConversationID")
        }
        saveConversationIndex()
    }

    // MARK: - Drafts and scroll anchors (usage-logic round)

    private static let draftsKey = "chat.drafts"

    func draft(for conversationID: UUID) -> String {
        drafts[conversationID] ?? ""
    }

    func setDraft(_ text: String, for conversationID: UUID) {
        if text.isEmpty {
            drafts[conversationID] = nil
        } else {
            drafts[conversationID] = text
        }
        saveDrafts()
    }

    private func loadDrafts() {
        guard let data = UserDefaults.standard.data(forKey: Self.draftsKey),
              let decoded = try? JSONDecoder().decode([String: String].self,
                                                      from: data)
        else { return }
        drafts = Dictionary(uniqueKeysWithValues: decoded.compactMap { entry in
            UUID(uuidString: entry.key).map { ($0, entry.value) }
        })
    }

    private func saveDrafts() {
        let encoded = Dictionary(uniqueKeysWithValues:
            drafts.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(encoded) {
            UserDefaults.standard.set(data, forKey: Self.draftsKey)
        }
    }

    /// The message the thread was scrolled to when
    /// iuL left it; re-entry lands back there.
    func scrollAnchor(for conversationID: UUID) -> UUID? {
        UserDefaults.standard.string(forKey: "chat.scrollAnchor.\(conversationID.uuidString)")
            .flatMap(UUID.init(uuidString:))
    }

    func setScrollAnchor(_ messageID: UUID?, for conversationID: UUID) {
        let key = "chat.scrollAnchor.\(conversationID.uuidString)"
        if let messageID {
            UserDefaults.standard.set(messageID.uuidString, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    // MARK: - Persistence (JSONL in Documents)

    /// Appends to a thread (usage-logic round):
    /// writes its JSONL line, mirrors into the live
    /// array when it is the current thread, and
    /// updates the list index (recency, preview,
    /// title, unread). System lines persist but
    /// never move the list.
    private func append(_ message: ChatMessage, to conversationID: UUID? = nil) {
        guard let target = conversationID ?? currentConversationID else { return }
        if target == currentConversationID {
            messages.append(message)
        }
        let url = conversationURL(target)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(message),
              let line = String(data: data, encoding: .utf8) else { return }
        let handle: FileHandle
        if FileManager.default.fileExists(atPath: url.path),
           let existing = try? FileHandle(forWritingTo: url) {
            handle = existing
            handle.seekToEndOfFile()
        } else {
            FileManager.default.createFile(atPath: url.path, contents: nil)
            guard let created = try? FileHandle(forWritingTo: url) else { return }
            handle = created
        }
        handle.write(Data((line + "\n").utf8))
        try? handle.close()
        searchTextCache[target] = nil
        noteAppended(message, to: target)
    }

    private func loadHistory() {
        guard let text = try? String(contentsOf: historyURL, encoding: .utf8) else {
            messages = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        messages = text.split(separator: "\n").compactMap {
            try? decoder.decode(ChatMessage.self, from: Data($0.utf8))
        }
    }
}
