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
/// 4. Short-input guard (port of the PC proxy v2.9 check,
///    after the 2026-12-17 phone test where "2" got
///    "你刚才说的那个数字，我在呢。", "3" got "我在呢，你在
///    说什么？" and "4" got "我在呢，你在数数。"): an input of
///    at most 4 characters containing a digit/letter must be
///    answered with that token actually caught (the token
///    itself, or a counting anchor like "数到"). A miss asks
///    ChatStore for the v2.9 retry ladder: retry once at
///    temp 0.9 with a prefill naming the token, again at
///    temp 0.6, then a deterministic fallback that prepends
///    "数到{digits}了，" to the best usable body — a short
///    input is never left uncaught.
/// 5. Cross-turn dedupe (PC proxy v2.7): a reply whose first
///    12 characters match the previous reply's opening is
///    retried once; the phone also treats consecutive
///    short-input replies both carrying "我在呢" as a
///    template repeat. ChatStore runs this check after the
///    short-input ladder, mirroring the proxy's order.
/// 6. If nothing usable survives, fall back to "嗯，我在。"
///    (short anchor inputs get the deterministic fallback).
enum ThinkFilter {

    enum Failure {
        case none
        /// Leak / empty / unclosed think: generic escalation.
        case generic
        /// Usable spoken text that failed the anchor check;
        /// `spoken` still carries the closed body so the
        /// deterministic fallback can reuse it.
        case shortInput
    }

    struct Result {
        var spoken: String
        var think: String
        var failure: Failure = .none
        var needsRetry: Bool { failure != .none }
    }

    static let fallback = "嗯，我在。"

    private static let leakMarkers = [
        "Thinking Process", "Analyze the Request", "Role:", "Character:",
        "User says", "最多", "不超过", "只能说", "字数", "一次最多"
    ]

    /// Sentence-initial markers of self-instruction that must never be
    /// spoken verbatim (PC proxy last-resort filter).
    private static let instructionPrefixes = ["他", "别", "不要", "不能"]

    /// `previousSpoken` is accepted for call-site symmetry;
    /// the dedupe comparison itself runs in ChatStore via
    /// `dedupeFails`, after the short-input ladder.
    static func process(_ raw: String,
                        userText: String = "",
                        previousSpoken _: String = "") -> Result {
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
            return Result(spoken: "", think: text, failure: .generic)
        }
        text = text.replacingOccurrences(of: "<think>", with: "")
            .replacingOccurrences(of: "</think>", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if text.isEmpty || looksLikeThink(text) {
            return Result(spoken: "", think: think, failure: .generic)
        }

        let closed = closeSentences(text)
        if closed.isEmpty {
            return Result(spoken: "", think: think, failure: .generic)
        }
        if !anchorOk(spoken: closed, userText: userText) {
            return Result(spoken: closed, think: think, failure: .shortInput)
        }
        return Result(spoken: closed, think: think, failure: .none)
    }

    // MARK: - Short-input guard (PC proxy v2.9 port)

    /// Fullwidth digits/letters folded to ASCII ("２" -> "2",
    /// "Ａ" -> "A") so anchor checks see one alphabet.
    static func normalizeFullwidth(_ text: String) -> String {
        var out = ""
        for ch in text {
            if let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 {
                switch scalar.value {
                case 0xFF10...0xFF19:
                    out.append(Character(UnicodeScalar(scalar.value - 0xFF10 + 0x30)!))
                    continue
                case 0xFF21...0xFF3A:
                    out.append(Character(UnicodeScalar(scalar.value - 0xFF21 + 0x41)!))
                    continue
                case 0xFF41...0xFF5A:
                    out.append(Character(UnicodeScalar(scalar.value - 0xFF41 + 0x61)!))
                    continue
                default:
                    break
                }
            }
            out.append(ch)
        }
        return out
    }

    /// The token a short input must have caught (proxy
    /// `shortinput_anchor_token`): input of at most 4
    /// characters containing a digit/letter; the digit run
    /// wins over the letter run. Nil for anything else.
    static func anchorToken(_ userText: String) -> String? {
        let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4 else { return nil }
        let normalized = normalizeFullwidth(trimmed)
        if let digits = firstRun(in: normalized, matching: { $0.isASCII && $0.isNumber }) {
            return digits
        }
        return firstRun(in: normalized, matching: { $0.isASCII && $0.isLetter })
    }

    private static func firstRun(in text: String,
                                 matching predicate: (Character) -> Bool) -> String? {
        var run = ""
        for ch in text {
            if predicate(ch) {
                run.append(ch)
            } else if !run.isEmpty {
                break
            }
        }
        return run.isEmpty ? nil : run
    }

    static func isDigitToken(_ token: String) -> Bool {
        !token.isEmpty && token.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Whether the reply caught the short input (proxy
    /// `short_input_anchor_ok`): it contains the input or its
    /// token, or — for digit tokens — a counting anchor
    /// ("数到" family) or the number's Chinese reading.
    static func anchorOk(spoken: String, userText: String) -> Bool {
        guard let token = anchorToken(userText) else { return true }
        let trimmed = normalizeFullwidth(
            userText.trimmingCharacters(in: .whitespacesAndNewlines))
        // Compare against the fullwidth-normalized reply too:
        // a reply echoing "２" has caught "2".
        let normalizedSpoken = normalizeFullwidth(spoken)
        if normalizedSpoken.contains(trimmed) || normalizedSpoken.contains(token) {
            return true
        }
        if isDigitToken(token) {
            if ["数到", "数着", "接着数", "陪你数"].contains(where: { spoken.contains($0) }) {
                return true
            }
            if catchesDigit(spoken, digits: token) { return true }
        }
        return false
    }

    static func isShortInput(_ userText: String) -> Bool {
        userText.trimmingCharacters(in: .whitespacesAndNewlines).count <= 6
    }

    /// Chinese reading for 0–999, so "四十四" counts as catching
    /// "44", "一百" counts for "100" and "两" counts for "2".
    static func chineseReading(of digits: String) -> [String] {
        guard let value = Int(digits), (0...999).contains(value) else { return [] }
        let ones = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
        if value < 10 {
            return value == 2 ? ["二", "两"] : [ones[value]]
        }
        if value < 100 {
            let tens = value / 10, rest = value % 10
            var reading = (tens == 1 ? "" : ones[tens]) + "十"
            if rest > 0 { reading += ones[rest] }
            return [reading]
        }
        let hundreds = value / 100, rest = value % 100
        var reading = ones[hundreds] + "百"
        if rest == 0 { return [reading] }
        if rest < 10 { return [reading + "零" + ones[rest]] }
        let tens = rest / 10, onesRest = rest % 10
        reading += ones[tens] + "十"
        if onesRest > 0 { reading += ones[onesRest] }
        return [reading]
    }

    static func catchesDigit(_ spoken: String, digits: String) -> Bool {
        if spoken.contains(digits) { return true }
        return chineseReading(of: digits).contains { spoken.contains($0) }
    }

    /// First 12 characters of the trimmed reply (proxy
    /// `opening_of`): the opening a listener hears as "the
    /// same start again".
    static func opening12(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(12))
    }

    /// Cross-turn dedupe (proxy v2.7): the new reply opens
    /// with the same 12 characters as the previous one. The
    /// phone adds the template collapse seen 2026-12-17:
    /// consecutive short-anchor replies both carrying
    /// "我在呢" count as a repeat even when the openings
    /// differ past the template.
    static func dedupeFails(spoken: String,
                            previousSpoken: String,
                            userText: String) -> Bool {
        guard !spoken.isEmpty, !previousSpoken.isEmpty else { return false }
        if opening12(spoken) == opening12(previousSpoken) { return true }
        if anchorToken(userText) != nil,
           spoken.contains("我在呢"), previousSpoken.contains("我在呢") {
            return true
        }
        return false
    }

    /// Deterministic fallback (proxy v2.9
    /// `shortinput_fallback_spoken`): the reply's opening is
    /// replaced with a token-catching lead — "数到{digits}了，"
    /// for digits, "收到{token}，" for letters — followed by
    /// the best usable body with filler heads stripped. The
    /// result always passes `anchorOk`.
    static func shortInputFallback(userText: String, spoken: String) -> String {
        guard let token = anchorToken(userText) else {
            return spoken.isEmpty ? fallback : spoken
        }
        var body = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip filler heads ("嗯", "好呀", "我在呢", ...) and
        // the punctuation that follows them, repeatedly, the
        // way the proxy's _FILLER_HEAD loop does.
        let fillers = ["我明白了", "明白了", "我在呢", "好呀", "好的",
                       "懂了", "我在", "嗯", "好", "呢"]
        var changed = true
        while changed {
            changed = false
            for filler in fillers where body.hasPrefix(filler) {
                body = String(body.dropFirst(filler.count))
                changed = true
                break
            }
            let stripped = body.drop(while: { "，、…。！？!? \t".contains($0) })
            if stripped.count != body.count {
                body = String(stripped)
                changed = true
            }
        }
        if body.isEmpty { body = "我陪你接着聊。" }
        let prefix = isDigitToken(token) ? "数到\(token)了，" : "收到\(token)，"
        var out = prefix + body
        if let last = out.last, !"。！？!?…".contains(last) {
            out += "。"
        }
        return String(out.prefix(200))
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
