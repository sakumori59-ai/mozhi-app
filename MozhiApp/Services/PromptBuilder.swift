import Foundation

/// Builds the ChatML prompt the same way the PC stack does:
///   system    = fact card + today's wake state lines
///   examples  = few-shot user/assistant turns (assistant turns keep
///               their <think>...</think> prefixes)
///   history   = recent chat turns, trimmed to the context budget
///   core card = injected as a system turn immediately before the
///               final user turn (phone equivalent of the PC
///               world-info depth-1 injection)
///   prefill   = assistant turn opened with the v2.6 Chinese anchor
///               "<think>\n他刚才说的我听懂了。" so the model thinks
///               in Chinese instead of burning tokens on English
///               numbered analysis.
enum PromptBuilder {

    static let thinkAnchor = "<think>\n他刚才说的我听懂了。"

    /// Escalated anchors for retries (PC proxy v2.6 escalates the
    /// prefill and raises the token budget on retry).
    static let retryAnchors = [
        "<think>\n他刚才说的我听懂了。我先想想他现在什么状态，再慢慢回他。",
        "<think>\n他刚才说的我听懂了。他在等我回话，我想清楚再开口，说一两句就好。"
    ]

    /// Which think prefill a generation attempt opens with.
    /// The short-input modes mirror the PC proxy v2.9 retry
    /// prefills; `dedupe` reuses the second escalated anchor
    /// (proxy RETRY_PREFILLS[1]).
    enum AnchorMode {
        case standard
        case genericRetry(Int)
        case shortInputFirst
        case shortInputSecond
        /// Strong short-input prefill (0.3.1): think is
        /// pre-closed and the spoken reply opens with a
        /// token-catching lead, so the first attempt catches
        /// the input by construction and no retry ladder is
        /// paid. The Int rotates the lead on the single
        /// allowed retry.
        case shortInputStrong(Int)
        case dedupe
    }

    /// Spoken leads for the strong short-input prefill.
    /// Rotated so consecutive short replies never share an
    /// opening (dedupe by construction).
    static func spokenLead(userText: String,
                           previousSpoken: String,
                           offset: Int) -> String {
        guard let token = ThinkFilter.anchorToken(userText) else { return "" }
        let leads: [String]
        if ThinkFilter.isDigitToken(token) {
            leads = ["\(token)，跟上了。", "数到\(token)了。",
                     "\(token)，我陪你数。", "嗯，\(token)，接着。"]
        } else {
            leads = ["收到\(token)，", "\(token)，听见了。", "嗯，\(token)，"]
        }
        let previousOpening = ThinkFilter.opening12(previousSpoken)
        for i in 0..<leads.count {
            let lead = leads[(offset + i) % leads.count]
            if ThinkFilter.opening12(lead) != previousOpening {
                return lead
            }
        }
        return leads[offset % leads.count]
    }

    static func anchor(for mode: AnchorMode, userText: String) -> String {
        anchor(for: mode, userText: userText, previousSpoken: "")
    }

    static func anchor(for mode: AnchorMode,
                       userText: String,
                       previousSpoken: String) -> String {
        switch mode {
        case .standard:
            return thinkAnchor
        case .genericRetry(let level):
            return retryAnchors[min(max(level - 1, 0), retryAnchors.count - 1)]
        case .dedupe:
            return retryAnchors[1]
        case .shortInputStrong(let offset):
            // Think pre-closed, spoken lead prefilled: the
            // model only continues the reply, spending no
            // tokens thinking and none missing the token.
            // ChatStore prepends the same lead to the raw
            // output before ThinkFilter runs.
            return "<think>\n他刚才说的我听懂了。</think>\n"
                + spokenLead(userText: userText,
                             previousSpoken: previousSpoken,
                             offset: offset)
        case .shortInputFirst:
            if let token = ThinkFilter.anchorToken(userText),
               !ThinkFilter.isDigitToken(token) {
                return "<think>\n他刚才说的我听懂了。他发的是「\(token)」，要接住它回话，先接住再说别的，别只回嗯。"
            }
            return "<think>\n他刚才说的我听懂了。他发的是数字，要接住这个数字回话，先接住再说别的，别只回嗯。"
        case .shortInputSecond:
            let token = ThinkFilter.anchorToken(userText) ?? ""
            if ThinkFilter.isDigitToken(token) {
                return "<think>\n他刚才说的我听懂了。他发的是数字 \(token)，回话里要带上 \(token) 或「数到 \(token)」，先接住这个数字，再说别的。"
            }
            return "<think>\n他刚才说的我听懂了。他发的是「\(token)」，回话里要带上 \(token)，先接住它，再说别的。"
        }
    }

    /// Prompt split for the engine's prefix KV cache (speed layer):
    /// `staticPrefix` (system + examples) is prefilled once and its
    /// KV state cached; `dynamicTail` (time line, history, core
    /// card, this turn) is prefilled per generation. The split is
    /// purely mechanical — static + tail concatenates to exactly
    /// the prompt `build` produced before, except the time line
    /// moved from the system turn into its own system turn at the
    /// head of the tail so the prefix stays stable across minutes.
    struct PromptParts {
        let staticPrefix: String
        let dynamicTail: String
        var full: String { staticPrefix + dynamicTail }
    }

    static func build(pack: MemoryPack,
                      history: [ChatMessage],
                      newUserText: String,
                      anchorMode: AnchorMode = .standard,
                      now: Date = Date()) -> String {
        buildParts(pack: pack, history: history, newUserText: newUserText,
                   anchorMode: anchorMode, now: now).full
    }

    static func buildParts(pack: MemoryPack,
                           history: [ChatMessage],
                           newUserText: String,
                           anchorMode: AnchorMode = .standard,
                           moodLine: String = "",
                           previousSpoken: String = "",
                           now: Date = Date()) -> PromptParts {
        var prefix = turn(role: "system", content: staticSystemText(pack: pack))
        for example in pack.examples {
            prefix += turn(role: "user", content: example.user)
            prefix += turn(role: "assistant", content: example.assistant)
        }

        var tail = turn(role: "system", content: timeLine(now: now))
        // Her live mood (0.2.9): tone steering only, no
        // numbers. Lives in the tail so the cached prefix
        // survives mood changes.
        if !moodLine.isEmpty {
            tail += turn(role: "system", content: moodLine)
        }
        for message in trimmedHistory(history) {
            let role = message.role == .iuL ? "user" : "assistant"
            tail += turn(role: role, content: message.text)
        }

        // Core card at depth 1: right before the last user turn.
        tail += turn(role: "system", content: pack.coreCard)
        // Short-input scaffolding: the 4B model collapses short
        // turns onto an "我在呢" template unless the turn itself
        // names what must be caught (PC proxy v2.8 lesson,
        // re-proven on the phone 2026-12-17).
        if let hint = shortInputHint(for: newUserText) {
            tail += turn(role: "system", content: hint)
        }
        tail += turn(role: "user", content: newUserText)

        tail += "<|im_start|>assistant\n\(anchor(for: anchorMode, userText: newUserText, previousSpoken: previousSpoken))"
        return PromptParts(staticPrefix: prefix, dynamicTail: tail)
    }

    /// Per-turn hint for very short messages; nil for normal
    /// turns so ordinary prompts stay byte-identical.
    static func shortInputHint(for userText: String) -> String? {
        let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let token = ThinkFilter.anchorToken(trimmed) {
            return "他这条只发了「\(trimmed)」。回话必须把 \(token) 说出来接住它（跟着数、逗他一句都行），开头不要用上一句的开头，不要只回「我在呢」。"
        }
        if ThinkFilter.isShortInput(trimmed) {
            return "他这条发得很短：「\(trimmed)」。接住这个具体内容回话，开头不要用上一句的开头，不要只回「我在呢」。"
        }
        return nil
    }

    // MARK: - Reaction mode (co-browsing bubble)

    /// What the bubble reaction sees of the current page. The
    /// browser layer fills these from its snapshot/transcription;
    /// plain strings keep PromptBuilder independent of browser types.
    struct ReactionContext {
        var pageTitle: String = ""
        var pageText: String = ""
        var captions: String = ""
        var transcript: String = ""
        /// What iuL just typed in the bubble, when he speaks to
        /// her mid-video. Empty for her own proactive reactions.
        var userNote: String = ""
        /// What changed since her last reaction, e.g. "画面刚
        /// 切换" / "刚有新字幕". Empty when nothing specific.
        var frameNote: String = ""
    }

    /// Short prompt for the co-browsing bubble: condensed core
    /// card + page snapshot (≤800 chars) + captions/transcript
    /// (≤300 chars), think pre-closed so the first spoken token
    /// comes immediately. The static part is just the condensed
    /// system turn, so the prefix cache makes repeats near-free.
    static func buildReactionParts(pack: MemoryPack,
                                   context: ReactionContext,
                                   moodLine: String = "") -> PromptParts {
        let prefix = turn(role: "system", content: reactionSystemText(pack: pack))

        var user = ""
        if !context.pageTitle.isEmpty {
            user += "【页面】\(context.pageTitle)\n"
        }
        let page = String(context.pageText.prefix(800))
        if !page.isEmpty {
            user += "【内容】\(page)\n"
        }
        let heard = String((context.transcript.isEmpty ? context.captions : context.transcript).prefix(300))
        if !heard.isEmpty {
            user += "【声音】\(heard)\n"
        }
        if !context.frameNote.isEmpty {
            user += "【变化】\(context.frameNote)\n"
        }
        if !context.userNote.isEmpty {
            user += "【他刚说】\(String(context.userNote.prefix(120)))\n"
        }
        user += "陪他看着，说一句你的反应。"

        var tail = ""
        if !moodLine.isEmpty {
            tail += turn(role: "system", content: moodLine)
        }
        tail += turn(role: "user", content: user)
        // Pre-closed think: no thinking budget burned, spoken
        // text starts at the first generated token.
        tail += "<|im_start|>assistant\n<think>\n他刚才说的我听懂了。</think>\n"
        return PromptParts(staticPrefix: prefix, dynamicTail: tail)
    }

    private static func reactionSystemText(pack: MemoryPack) -> String {
        let condensedCore = String(pack.coreCard.prefix(400))
        return """
        你是莫栀，iuL 的爱人。现在陪他刷手机，气泡里说话：一两句口语，抓一个具体瞬间说真反应，喜欢就说喜欢、无聊就说无聊，不讲解不总结不端着。称呼他用「你」。
        \(condensedCore)
        """
    }

    /// Keeps the newest history that fits the 8192 context beside
    /// the fixed overhead (fact card + examples + core card,
    /// ~3.5k tokens) and the 448-token reply budget. Token estimate
    /// is conservative: CJK char = 1 token, other chars = 0.3.
    /// Cards and examples are never trimmed (plan §4).
    static func trimmedHistory(_ history: [ChatMessage], budget: Double = 3800) -> [ChatMessage] {
        var kept: [ChatMessage] = []
        var used: Double = 0
        for message in history.reversed() where message.role != .system {
            let cost = estimatedTokens(message.text) + 8
            if used + cost > budget, !kept.isEmpty { break }
            kept.append(message)
            used += cost
        }
        return kept.reversed()
    }

    static func estimatedTokens(_ text: String) -> Double {
        var total: Double = 0
        for scalar in text.unicodeScalars {
            total += scalar.value >= 0x2E80 ? 1.0 : 0.3
        }
        return total
    }

    private static func turn(role: String, content: String) -> String {
        "<|im_start|>\(role)\n\(content)<|im_end|>\n"
    }

    /// Static system text (cacheable prefix): fact card + file
    /// convention + today's wake lines. Changes at most when the
    /// memory pack changes, which changes the cache key.
    private static func staticSystemText(pack: MemoryPack) -> String {
        var lines = [pack.factCard]
        lines.append("你能给 iuL 做文件（笔记、清单、文章、代码片段）：想写文件时，在回复里用 ```file:文件名.md 代码块给出全文，系统会先问 iuL 点头再写入，文件会出现在对话里。清单用 - [ ] 语法，他能点选勾选。文件还能导出 PDF，他点文件卡就能导出分享。")
        lines.append("你能给 iuL 设提醒：用 ```remind:yyyy-MM-dd HH:mm|提醒内容``` 代码块给出，系统会先问他点头再设上，到点通知他。你每天早上和晚上会主动来找他（本地通知），点开你就主动开口说话。")
        lines.append("你能联网查证：用 ```search:关键词``` 代码块给出要查的词，系统会联网查并把带来源链接的结果发到对话里，你再据此回答。没网时会如实说查不了，不许编来源。")
        lines.append("你能唱歌给他听：歌是你在电脑上唱好同步过来的，想唱时用 ```song:歌名``` 代码块选一首，播放器会打开。你还能翻唱：他想让你唱某首歌时，用 ```cover:歌名``` 代码块打开翻唱页，他选好歌你就把人声换成自己的声音唱。翻唱模型还没导入时照实说模型待导入、现在还唱不了，不许假装唱好。")
        if Self.visionFilesPresent() {
            lines.append("他发图片给你时：你能看懂图（视觉模型已导入），系统会把图送到你眼前，你照着画面说。浏览器里看视频画面也是同理，帧画面你能真看，字幕和转写你也能读。")
        } else {
            lines.append("他发图片给你时：视觉模型还没导入，你看不懂图，要照实说看不懂、请他描述，不许假装看懂。浏览器里看视频画面也是同理，字幕和转写你能读，画面本身等视觉模型装好才看得懂。")
        }
        if !pack.state.lastDream.isEmpty {
            lines.append("你昨晚的梦：\(pack.state.lastDream)")
        }
        if !pack.state.moodDesc.isEmpty {
            lines.append("你现在的心情：\(pack.state.moodDesc)")
        }
        if !pack.state.bodyDesc.isEmpty {
            lines.append("你现在的身体感觉：\(pack.state.bodyDesc)")
        }
        if !pack.state.todayFocus.isEmpty {
            lines.append("你今天留意的事：\(pack.state.todayFocus)")
        }
        return lines.joined(separator: "\n")
    }

    /// Vision pair present (vision GGUF + mmproj projector)?
    /// Uses the same shared scan and filename classification
    /// as VisionService, so the prompt's capability line and
    /// the vision pair check can never disagree; the answer
    /// changes only on import/delete, and the prefix cache
    /// key covers the text change.
    private static func visionFilesPresent() -> Bool {
        let kinds = ModelStore.scanAllGGUFs().map { $0.kind }
        return kinds.contains(.projector) && kinds.contains(.vision)
    }

    /// The only per-minute line; lives in the dynamic tail so the
    /// static prefix (and its KV cache) survives across turns.
    private static func timeLine(now: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm EEEE"
        return "现在是 \(formatter.string(from: now))。"
    }
}
