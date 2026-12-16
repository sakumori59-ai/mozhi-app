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

    static func build(pack: MemoryPack,
                      history: [ChatMessage],
                      newUserText: String,
                      retryLevel: Int = 0,
                      now: Date = Date()) -> String {
        var prompt = ""

        prompt += turn(role: "system", content: systemText(pack: pack, now: now))

        for example in pack.examples {
            prompt += turn(role: "user", content: example.user)
            prompt += turn(role: "assistant", content: example.assistant)
        }

        for message in history where message.role != .system {
            let role = message.role == .iuL ? "user" : "assistant"
            prompt += turn(role: role, content: message.text)
        }

        // Core card at depth 1: right before the last user turn.
        prompt += turn(role: "system", content: pack.coreCard)
        prompt += turn(role: "user", content: newUserText)

        let anchor = retryLevel == 0
            ? thinkAnchor
            : retryAnchors[min(retryLevel - 1, retryAnchors.count - 1)]
        prompt += "<|im_start|>assistant\n\(anchor)"
        return prompt
    }

    private static func turn(role: String, content: String) -> String {
        "<|im_start|>\(role)\n\(content)<|im_end|>\n"
    }

    private static func systemText(pack: MemoryPack, now: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm EEEE"
        var lines = [pack.factCard]
        lines.append("现在是 \(formatter.string(from: now))。")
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
}
