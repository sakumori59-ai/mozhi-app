import Foundation

/// Post-processing equivalent of the PC think proxy v2.6
/// (mozhi-think-proxy.py). The phone has no proxy process, so the
/// same rules run in-process on the raw model output:
///
/// 1. Split <think>...</think> from spoken text. The PC proxy also
///    repairs a missing opening tag; here the prompt prefills
///    "<think>\n他刚才说的我听懂了。" so the model continues inside
///    the think block and only has to close it.
/// 2. Detect think leaks (English analysis markers, numbered
///    analysis, mostly-ASCII text, constraint sentences) in the
///    spoken part -> caller retries with an escalated anchor.
/// 3. Close spoken text at at most 3 sentences, drop duplicate
///    sentences (any position), truncate glued repeats.
/// 4. If nothing usable survives, fall back to "嗯，我在。".
enum ThinkFilter {

    struct Result {
        var spoken: String
        var think: String
        var needsRetry: Bool
    }

    static let fallback = "嗯，我在。"

    private static let leakMarkers = [
        "Thinking Process", "Analyze the Request", "Role:", "Character:",
        "User says", "最多", "不超过", "只能说", "字数", "一次最多"
    ]

    /// Sentence-initial markers of self-instruction that must never be
    /// spoken verbatim (PC proxy last-resort filter).
    private static let instructionPrefixes = ["他", "别", "不要", "不能"]

    static func process(_ raw: String) -> Result {
        var text = raw
        var think = ""

        if let open = text.range(of: "<think>"),
           let close = text.range(of: "</think>"),
           open.lowerBound < close.lowerBound {
            think = String(text[open.upperBound..<close.lowerBound])
            text = String(text[close.upperBound...])
        } else if let close = text.range(of: "</think>") {
            // Missing opening tag (Qwen3.5 quirk the PC proxy repairs):
            // everything before the close is think.
            think = String(text[..<close.lowerBound])
            text = String(text[close.upperBound...])
        } else if text.hasPrefix("<think>") {
            // Unclosed think: model burned its budget thinking.
            return Result(spoken: "", think: text, needsRetry: true)
        }
        text = text.replacingOccurrences(of: "<think>", with: "")
            .replacingOccurrences(of: "</think>", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if text.isEmpty || looksLikeThink(text) {
            return Result(spoken: "", think: think, needsRetry: true)
        }

        let closed = closeSentences(text)
        if closed.isEmpty {
            return Result(spoken: "", think: think, needsRetry: true)
        }
        return Result(spoken: closed, think: think, needsRetry: false)
    }

    static func looksLikeThink(_ text: String) -> Bool {
        for marker in leakMarkers where text.contains(marker) {
            return true
        }
        // Numbered English analysis, e.g. "1. **Analyze ..."
        if text.range(of: #"^\s*\d+\.\s*\*{0,2}[A-Z]"#,
                      options: .regularExpression) != nil {
            return true
        }
        // Mostly-ASCII text in a Chinese reply is analysis, not speech.
        let letters = text.filter { $0.isLetter }
        guard letters.count >= 20 else { return false }
        let ascii = letters.filter { $0.isASCII }.count
        return Double(ascii) / Double(letters.count) > 0.6
    }

    /// Keep at most 3 sentences, remove duplicate sentences anywhere,
    /// cut glued repeats ("我在我在我在"), drop self-instruction
    /// sentences. Returns "" when nothing speakable remains.
    static func closeSentences(_ text: String) -> String {
        var sentences: [String] = []
        var current = ""
        for ch in text {
            current.append(ch)
            if "。！？…".contains(ch) {
                sentences.append(current)
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            // Unterminated tail: keep only if it reads complete enough;
            // a tail ending in a comma is a truncation, drop it.
            if !tail.hasSuffix("，") && !tail.hasSuffix(",") {
                sentences.append(tail)
            }
        }

        var seen = Set<String>()
        var kept: [String] = []
        for sentence in sentences {
            let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if instructionPrefixes.contains(where: { trimmed.hasPrefix($0) }),
               trimmed.count <= 24, kept.isEmpty {
                continue // leading self-instruction, never spoken
            }
            if seen.contains(trimmed) { continue }
            seen.insert(trimmed)
            kept.append(trimmed)
            if kept.count == 3 { break }
        }
        var joined = kept.joined()
        joined = truncateGluedRepeat(joined)
        return joined.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "我在我在我在" -> "我在"; only for exact short repeats.
    private static func truncateGluedRepeat(_ text: String) -> String {
        let chars = Array(text)
        guard chars.count >= 6 else { return text }
        for unit in 2...6 where chars.count >= unit * 3 {
            let head = Array(chars[0..<unit])
            var repeats = 0
            var i = 0
            while i + unit <= chars.count,
                  Array(chars[i..<(i + unit)]) == head {
                repeats += 1
                i += unit
            }
            if repeats >= 3 && i == chars.count {
                return String(head)
            }
        }
        return text
    }
}
