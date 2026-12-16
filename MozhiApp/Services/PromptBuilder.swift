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
                      retryLevel: Int = 0,
                      now: Date = Date()) -> String {
        buildParts(pack: pack, history: history, newUserText: newUserText,
                   retryLevel: retryLevel, now: now).full
    }

    static func buildParts(pack: MemoryPack,
                           history: [ChatMessage],
                           newUserText: String,
                           retryLevel: Int = 0,
                           now: Date = Date()) -> PromptParts {
        var prefix = turn(role: "system", content: staticSystemText(pack: pack))
        for example in pack.examples {
            prefix += turn(role: "user", content: example.user)
            prefix += turn(role: "assistant", content: example.assistant)
        }

        var tail = turn(role: "system", content: timeLine(now: now))
        for message in trimmedHistory(history) {
            let role = message.role == .iuL ? "user" : "assistant"
            tail += turn(role: role, content: message.text)
        }

        // Core card at depth 1: right before the last user turn.
        tail += turn(role: "system", content: pack.coreCard)
        tail += turn(role: "user", content: newUserText)

        let anchor = retryLevel == 0
            ? thinkAnchor
            : retryAnchors[min(retryLevel - 1, retryAnchors.count - 1)]
        tail += "<|im_start|>assistant\n\(anchor)"
        return PromptParts(staticPrefix: prefix, dynamicTail: tail)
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
    }

    /// Short prompt for the co-browsing bubble: condensed core
    /// card + page snapshot (≤800 chars) + captions/transcript
    /// (≤300 chars), think pre-closed so the first spoken token
    /// comes immediately. The static part is just the condensed
    /// system turn, so the prefix cache makes repeats near-free.
    static func buildReactionParts(pack: MemoryPack,
                                   context: ReactionContext) -> PromptParts {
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
        user += "陪他看着，说一句你的反应。"

        var tail = turn(role: "user", content: user)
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
        lines.append("你能给 iuL 做文件（笔记、清单、文章、代码片段）：想写文件时，在回复里用 ```file:文件名.md 代码块给出全文，系统会先问 iuL 点头再写入，文件会出现在对话里。清单用 - [ ] 语法，他能点选勾选。")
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

    /// The only per-minute line; lives in the dynamic tail so the
    /// static prefix (and its KV cache) survives across turns.
    private static func timeLine(now: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm EEEE"
        return "现在是 \(formatter.string(from: now))。"
    }
}
