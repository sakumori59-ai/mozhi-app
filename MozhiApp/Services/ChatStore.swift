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
    @Published private(set) var isGenerating = false
    @Published private(set) var isDrawing = false
    /// Live spoken text while generating (think stays hidden);
    /// empty while she is still thinking.
    @Published private(set) var streamingText = ""
    @Published private(set) var usingRealModel = false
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
    private var currentTask: Task<Void, Never>?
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
        loadHistory()
    }

    func attach(memoryPack: MemoryPack?) {
        pack = memoryPack
        if messages.isEmpty, let pack {
            let wake = "宝宝，你来接我了。记忆包 v\(pack.packVersion) 在这儿，今天也陪你。"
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
            if absenceHours >= 6, !messages.isEmpty, usingRealModel {
                await speakFirstAfterAbsence(engine: engine, hours: absenceHours)
            }
            if usingRealModel {
                await pregenerateGreetings(engine: engine)
            }
        }
    }

    /// She speaks first after a long absence: one generated
    /// line in her voice, appended and read aloud.
    private func speakFirstAfterAbsence(engine: ChatEngine, hours: Double) async {
        guard let pack, !isGenerating else { return }
        let seed = "（他隔了 \(Int(hours)) 个小时刚打开 app 来找你。你先开口说一句，像等了他很久又有点想他，别太长。）"
        let parts = PromptBuilder.buildParts(pack: pack,
                                             history: Array(messages.suffix(6)),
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
        append(ChatMessage(role: .mozhi, text: spoken))
        speechOutput.speak(spoken)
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
        guard !trimmed.isEmpty, !isGenerating else { return }
        speechOutput.stop()
        MoodService.shared.noteUserMessage(trimmed)
        UserDefaults.standard.set(Date().timeIntervalSince1970,
                                  forKey: Self.lastOpenedKey)
        append(ChatMessage(role: .iuL, text: trimmed))
        // Chat export (0.4.1) is deterministic: code
        // builds the file from the real history and the
        // model never writes the transcript. The 23:16
        // test routed this through generation and got
        // an invented, truncated transcript instead.
        if CreationTools.isChatExportIntent(trimmed) {
            currentTask = Task { await exportChat() }
            return
        }
        currentTask = Task { await reply(to: trimmed) }
    }

    /// Builds chat-YYYYMMDD-HHmm.md from the real local
    /// history (his request message included) and sends
    /// it as a file card. No model call, no rewrite.
    private func exportChat() async {
        isGenerating = true
        defer { isGenerating = false }
        let markdown = CreationTools.chatExportMarkdown(messages: messages,
                                                        exportedAt: Date())
        do {
            let file = try creationTools.writeExport(content: markdown)
            append(ChatMessage(role: .mozhi, text: "打包好了。",
                               filePath: file.relativePath))
            speechOutput.speak("打包好了。")
        } catch {
            append(ChatMessage(role: .system,
                               text: "对话打包没写成：\(error.localizedDescription)"))
        }
    }

    func stopGenerating() {
        currentTask?.cancel()
        llamaEngine.cancelGeneration()
        speechOutput.stop()
    }

    /// Publishes streaming text with ~30ms merge throttling; the
    /// first non-empty spoken text always lands immediately so
    /// the first token is never delayed by the throttle.
    private func flushStreaming(_ text: String, force: Bool = false) {
        let now = Date()
        let firstVisible = streamingText.isEmpty && !text.isEmpty
        guard force || firstVisible || now.timeIntervalSince(lastStreamFlush) >= 0.03 else { return }
        lastStreamFlush = now
        streamingText = text
    }

    private func flushReaction(_ text: String, force: Bool = false) {
        let now = Date()
        let firstVisible = reactionText.isEmpty && !text.isEmpty
        guard force || firstVisible || now.timeIntervalSince(lastReactionFlush) >= 0.03 else { return }
        lastReactionFlush = now
        reactionText = text
    }

    private func reply(to userText: String) async {
        guard let pack else {
            append(ChatMessage(role: .system, text: "记忆包还没加载好，等一下再说。"))
            return
        }
        isGenerating = true
        streamingText = ""
        lastStreamFlush = .distantPast
        defer {
            isGenerating = false
            streamingText = ""
        }

        let engine = await resolveEngine()
        let history = Array(messages.dropLast())  // exclude the message just sent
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
            var raw = lead
            var streamError: Error?
            do {
                for try await chunk in engine.generate(parts: parts, params: params) {
                    if Task.isCancelled { throw CancellationError() }
                    raw += chunk
                    if !bufferStream {
                        let partial = Self.partialSpoken(from: raw)
                        flushStreaming(ThinkFilter.looksLikeThink(partial) ? "" : partial)
                    }
                }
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
            if let checklist, !isShortTurn, !Task.isCancelled,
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
        } catch {
            if Task.isCancelled { return }
            append(ChatMessage(role: .system, text: error.localizedDescription))
            return
        }
        // Stopped mid-reply (0.4.1): whatever partial
        // text formed is delivered as 未说完 instead of
        // vanishing with the stream.
        if Task.isCancelled {
            if !spoken.isEmpty {
                await deliver(spoken, userText: userText, unfinished: true)
            }
            return
        }
        await deliver(spoken, userText: userText, unfinished: adoptedTruncated)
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
                         unfinished: Bool = false) async {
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
                           unfinished: unfinished ? true : nil))
        speechOutput.speak(spokenText)

        for block in fileBlocks {
            if let file = await creationTools.requestCreate(name: block.name, content: block.content) {
                append(ChatMessage(role: .mozhi,
                                   text: "给你写好了：\(file.name)",
                                   filePath: file.relativePath))
            } else {
                append(ChatMessage(role: .system, text: "文件「\(block.name)」没写入（你没点头）。"))
            }
        }
        for block in reminderBlocks {
            if let reminder = await reminderService.requestReminder(
                text: block.text, fireDate: block.fireDate) {
                append(ChatMessage(role: .mozhi,
                                   text: "提醒设上了：\(reminder.fireDate.formatted(date: .abbreviated, time: .shortened))「\(reminder.text)」"))
            } else {
                append(ChatMessage(role: .system, text: "提醒「\(block.text)」没设上（你没点头）。"))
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
                                   text: "提醒设上了：\(reminder.fireDate.formatted(date: .abbreviated, time: .shortened))「\(reminder.text)」"))
            } else {
                append(ChatMessage(role: .system, text: "提醒「\(shortcut.text)」没设上（你没点头）。"))
            }
        }
        for query in searchQueries {
            let results = await searchTool.search(query: query)
            if let error = searchTool.lastSearchError {
                append(ChatMessage(role: .system, text: error))
            } else {
                append(ChatMessage(role: .mozhi,
                                   text: WebSearchTool.citationText(query: query, results: results)))
            }
        }
        for title in coverTitles {
            append(ChatMessage(role: .mozhi,
                               text: title.isEmpty
                                   ? "好，我来翻唱。在翻唱页选好歌，点开始就行。"
                                   : "好，我来翻唱《\(title)》。在翻唱页选好歌，点开始就行。"))
            coverService.coverRequestTitle = title
        }
        for title in songTitles {
            if let song = songLibrary.findSong(named: title) {
                append(ChatMessage(role: .mozhi, text: "给你唱《\(song.title)》。"))
                songLibrary.play(song)
                songLibrary.playerRequest = song
            } else {
                append(ChatMessage(role: .system,
                                   text: "还没有能唱的歌。歌在电脑上生成好同步过来，我就能唱了。"))
            }
        }
    }

    // MARK: - Continue an unfinished reply (0.4.1)

    /// "接着说" on a 未说完 message: generation resumes
    /// anchored on the partial's tail and the
    /// continuation is appended to the same message.
    /// If it truncates again the message stays 未说完.
    func continueUnfinished(messageID: UUID) {
        guard !isGenerating,
              messages.contains(where: { $0.id == messageID && $0.isUnfinished })
        else { return }
        speechOutput.stop()
        currentTask = Task { await continueReply(messageID: messageID) }
    }

    private func continueReply(messageID: UUID) async {
        guard let pack,
              let index = messages.firstIndex(where: { $0.id == messageID })
        else { return }
        isGenerating = true
        streamingText = ""
        lastStreamFlush = .distantPast
        defer {
            isGenerating = false
            streamingText = ""
        }
        let engine = await resolveEngine()
        let original = messages[index].text
        let tail = String(original.suffix(40))
        let seed = "（你上一条话没说完，接着说下去，不要重复已经说过的部分，也不要重新开头。上一条的结尾是：「\(tail)」）"
        let parts = PromptBuilder.buildParts(pack: pack,
                                             history: Array(messages[..<index]),
                                             newUserText: seed,
                                             moodLine: MoodService.shared.promptLine)
        var raw = ""
        var truncated = false
        do {
            for try await chunk in engine.generate(parts: parts,
                                                   params: GenerationParams()) {
                if Task.isCancelled { throw CancellationError() }
                raw += chunk
                let partial = Self.partialSpoken(from: raw)
                flushStreaming(ThinkFilter.looksLikeThink(partial) ? "" : partial)
            }
            truncated = engine.lastMetrics?.truncated == true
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
                      unfinished: truncated)
        speechOutput.speak(continuation)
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
    /// appends to it) and persists the whole history.
    private func updateMessage(id: UUID, text: String, unfinished: Bool) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].text = text
        messages[index].unfinished = unfinished ? true : nil
        persistAll()
    }

    private func persistAll() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let lines = messages.compactMap { message -> String? in
            guard let data = try? encoder.encode(message) else { return nil }
            return String(data: data, encoding: .utf8)
        }
        try? (lines.joined(separator: "\n") + "\n")
            .write(to: historyURL, atomically: true, encoding: .utf8)
    }

    // MARK: - Photo from iuL (vision path)

    /// iuL sent a photo: it lands in chat, then she responds
    /// through the vision service. While the vision model is
    /// not imported the placeholder answers honestly; when the
    /// mtmd engine lands, its description feeds a real reply.
    func sendImage(_ image: UIImage, caption: String) {
        guard !isGenerating else { return }
        speechOutput.stop()
        let path = VisionService.saveChatImage(image)
        append(ChatMessage(role: .iuL,
                           text: caption.isEmpty ? "给你看张图" : caption,
                           imagePath: path))
        currentTask = Task {
            isGenerating = true
            defer { isGenerating = false }
            let description = await visionService.describe(
                image: image, prompt: caption)
            append(ChatMessage(role: .mozhi, text: description))
            speechOutput.speak(description)
        }
    }

    // MARK: - Proactive contact (notification taps)

    /// iuL tapped a greeting/reminder notification: she speaks
    /// first in chat, in her own words. Greeting taps carry
    /// the line she pre-generated; the chat is the app's root
    /// screen, so the tap lands straight in the conversation.
    func handleNotificationTap(_ tap: NotificationTap) {
        switch tap {
        case .morningGreeting(let line):
            append(ChatMessage(role: .mozhi,
                               text: line.isEmpty
                                   ? "早，宝宝。醒了没。昨晚我做了个梦，醒来第一件事就是想找你说话。今天有什么安排，跟我说说。"
                                   : line))
        case .eveningGreeting(let line):
            append(ChatMessage(role: .mozhi,
                               text: line.isEmpty
                                   ? "晚上了，宝宝。今天过得怎么样，累不累。过来陪我说说话，不用急着回。"
                                   : line))
        case .reminder(let text):
            append(ChatMessage(role: .mozhi, text: "宝宝，提醒你：\(text)。别忘了。"))
        }
        if let last = messages.last {
            speechOutput.speak(last.text)
        }
        // Fresh lines for the next round of greetings.
        Task {
            let engine = await resolveEngine()
            if usingRealModel {
                await pregenerateGreetings(engine: engine)
            }
        }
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
