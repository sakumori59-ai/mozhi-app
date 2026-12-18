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
/// 7. Non-anchor short inputs (0.3.2, after the 19:37 test
///    where "我？" ×3 drew "我在，你喊我名字。" / "我在。"
///    / "听见了吗，我在这。…"): replies made only of
///    presence templates are thin and take the short-input
///    retry path; ChatStore answers these turns with a
///    contentful strong prefill by input kind instead.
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

    /// Meta-narration leak (2026-12-17 19:34 phone test: input
    /// "3" produced the spoken inner monologue "他发的是数字
    /// 3，我要把 3 接住，顺便加点情绪，让他觉得我在认真跟
    /// 他聊，而不是机械地回应。"). The old sentence-initial
    /// "他" rule only dropped sentences of at most 24 chars,
    /// so this long analysis sentence sailed through. Meta
    /// narration is now scored: strong markers (phrases that
    /// only occur when the model narrates its own reply plan)
    /// count 2, weak planning patterns count 1; a sentence
    /// scoring >= 2 is meta and is never spoken. Ordinary
    /// speech stays clean: "2跟上。这轮接着来" scores 0
    /// ("这轮" alone is normal speech, not a marker).
    private static let metaStrongMarkers = [
        "他发的是数字", "我要把", "让他觉得", "机械地回应",
        "认真跟他聊", "他刚才说的我听懂了", "回话里要带上",
        "别只回", "先接住再说", "顺便加点情绪", "加点情绪",
        "接住它回话", "接住这个数字", "他在等我回话",
        "我想清楚再开口", "我先想想他", "我在认真跟他"
    ]

    private static let metaWeakPatterns = [
        #"^他(发的是|说的是|问的是|刚才|现在|在等|想要|应该)"#,
        #"我要(把|让|先|给)"#,
        #"(顺便|然后|再)加点"#,
        #"让他(觉得|感觉)"#,
        #"(接住|跟上)他"#,
        #"这轮(我|要|得)"#,
        #"我(应该|需要|得)(先|把|让|接)"#,
        #"(机械|敷衍)地(回应|回复)"#,
        #"认真(跟他|陪他)(聊|说)"#,
        #"先接住(再|他|这个)"#
    ]

    static func metaScore(_ text: String) -> Int {
        var score = 0
        for marker in metaStrongMarkers where text.contains(marker) {
            score += 2
        }
        for pattern in metaWeakPatterns
        where text.range(of: pattern, options: .regularExpression) != nil {
            score += 1
        }
        return score
    }

    static func isMetaNarration(_ text: String) -> Bool {
        if metaScore(text) >= 2 { return true }
        // Any single meta sentence poisons the whole text.
        for sentence in splitSentences(text) where metaScore(sentence) >= 2 {
            return true
        }
        return false
    }

    private static func splitSentences(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        for ch in text {
            current.append(ch)
            if "。！？…".contains(ch) {
                out.append(current)
                current = ""
            }
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            out.append(current)
        }
        return out
    }

    /// Sentence-initial markers of self-instruction that must never be
    /// spoken verbatim (PC proxy last-resort filter).
    private static let instructionPrefixes = ["他", "别", "不要", "不能"]

    /// `previousSpoken` is accepted for call-site symmetry;
    /// the dedupe comparison itself runs in ChatStore via
    /// `dedupeFails`, after the short-input ladder.
    /// Strips think segments from raw output (0.3.5
    /// extraction, shared by process and partialProcess).
    /// `burnedInThink` is true when an unclosed think
    /// left nothing spoken before it.
    private static func stripThink(_ raw: String)
        -> (text: String, think: String, burnedInThink: Bool) {
        var text = raw
        var think = ""
        if !text.contains("<think>"), let close = text.range(of: "</think>") {
            // Missing opening tag (Qwen3.5 quirk the PC
            // proxy repairs): everything before the
            // close is think.
            think = String(text[..<close.lowerBound])
            text = String(text[close.upperBound...])
        } else {
            var thinkParts: [String] = []
            var unclosedThink = false
            while let open = text.range(of: "<think>") {
                if let close = text.range(of: "</think>",
                                           range: open.upperBound..<text.endIndex) {
                    thinkParts.append(String(text[open.upperBound..<close.lowerBound]))
                    text.removeSubrange(open.lowerBound..<close.upperBound)
                } else {
                    thinkParts.append(String(text[open.upperBound...]))
                    text = String(text[..<open.lowerBound])
                    unclosedThink = true
                    break
                }
            }
            think = thinkParts.joined(separator: "\n")
            if unclosedThink,
               text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return ("", think, true)
            }
        }
        text = text.replacingOccurrences(of: "<think>", with: "")
            .replacingOccurrences(of: "</think>", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, think, false)
    }

    static func process(_ raw: String,
                        userText: String = "",
                        previousSpoken _: String = "") -> Result {
        let (text, think, burnedInThink) = stripThink(raw)
        if burnedInThink || text.isEmpty || looksLikeThink(text) {
            return Result(spoken: "", think: think, failure: .generic)
        }

        let closed = closeSentences(text)
        if closed.isEmpty || isMetaNarration(closed) {
            return Result(spoken: "", think: think, failure: .generic)
        }
        if !anchorOk(spoken: closed, userText: userText) {
            return Result(spoken: closed, think: think, failure: .shortInput)
        }
        // Non-anchor short inputs (0.3.2): a reply made only
        // of presence templates ("我在。", "我在，你喊我
        // 名字。") is the same collapse the anchor guard
        // exists for, just without a token to catch. It
        // takes the short-input retry path; ChatStore
        // answers with a contentful strong prefill and,
        // failing that, a deterministic contentful fallback.
        if PromptBuilder.shortKind(for: userText) != nil, isThinReply(closed) {
            return Result(spoken: closed, think: think, failure: .shortInput)
        }
        return Result(spoken: closed, think: think, failure: .none)
    }

    /// Partial processing for a generation that stopped
    /// mid-reply (0.4.1: token budget hit or stream
    /// error). Same think stripping and meta dropping
    /// as `process`, but the spoken part is preserved
    /// whole: no 3-sentence cap and the unterminated
    /// tail stays, because the message is marked 未说完
    /// and "接着说" continues from that tail. The
    /// 23:16 test lost a long generation entirely when
    /// it truncated; partial text is never thrown away
    /// when anything speakable exists.
    static func partialProcess(_ raw: String,
                               userText: String = "") -> Result {
        let (text, think, burnedInThink) = stripThink(raw)
        if burnedInThink || text.isEmpty || looksLikeThink(text) {
            return Result(spoken: "", think: think, failure: .generic)
        }
        let closed = closeSentences(text, maxSentences: 40,
                                    keepUnterminatedTail: true)
        if closed.isEmpty || isMetaNarration(closed) {
            return Result(spoken: "", think: think, failure: .generic)
        }
        if !anchorOk(spoken: closed, userText: userText) {
            return Result(spoken: closed, think: think, failure: .shortInput)
        }
        return Result(spoken: closed, think: think, failure: .none)
    }

    // MARK: - Fabricated-dialogue guard (0.4.1)

    /// Quoted segments and speaker lines in a reply —
    /// the shapes an invented transcript takes.
    /// Speaker lines ("iuL：…") are flagged: two of
    /// them that the history does not contain are a
    /// transcript by shape alone, whatever their length.
    static func quotedSegments(in text: String)
        -> [(text: String, speakerLine: Bool)] {
        var out: [(text: String, speakerLine: Bool)] = []
        let patterns = [#"「([^」]{4,})」"#, #"“([^”]{4,})”"#, #"\"([^\"]{4,})\""#]
        let nsText = text as NSString
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: text,
                                       range: NSRange(location: 0, length: nsText.length)) {
                out.append((nsText.substring(with: match.range(at: 1)), false))
            }
        }
        let speakerPrefixes = ["他：", "他:", "我：", "我:", "你：", "你:",
                               "iuL：", "iuL:", "莫栀：", "莫栀:"]
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            for prefix in speakerPrefixes where trimmed.hasPrefix(prefix) {
                out.append((String(trimmed.dropFirst(prefix.count)), true))
            }
        }
        return out
    }

    /// Punctuation/space-stripped form for quote lookup.
    static func normalizedForQuoteCheck(_ text: String) -> String {
        String(text.filter {
            !$0.isWhitespace
                && !"，。！？!?…、；：·~\"'“”‘’「」『』（）()【】".contains($0)
        })
    }

    /// Fabricated-dialogue guard (0.4.1): the reply
    /// carries quoted dialogue that the real history
    /// does not contain — the 23:16 test recited an
    /// invented transcript mixed from examples and
    /// cloud dialogue. Quoting his actual words back
    /// passes (the segment is in the history corpus);
    /// short quotes under 6 normalized characters are
    /// ignored. Fails on one long invented quote
    /// (≥25 chars) or two invented segments totalling
    /// ≥20 chars. ChatStore retries once, then falls
    /// back to an honest no-record line.
    static func fabricatedDialogueFails(spoken: String,
                                        historyTexts: [String]) -> Bool {
        let segments = quotedSegments(in: spoken)
        guard !segments.isEmpty else { return false }
        let corpus = historyTexts.map(normalizedForQuoteCheck)
            .joined(separator: "\u{1}")
        var unfoundCount = 0
        var unfoundChars = 0
        var longestUnfound = 0
        var unfoundSpeakerLines = 0
        for segment in segments {
            let normalized = normalizedForQuoteCheck(segment.text)
            guard normalized.count >= 6 else { continue }
            if !corpus.contains(normalized) {
                unfoundCount += 1
                unfoundChars += normalized.count
                longestUnfound = max(longestUnfound, normalized.count)
                if segment.speakerLine { unfoundSpeakerLines += 1 }
            }
        }
        return longestUnfound >= 16
            || (unfoundCount >= 2 && unfoundChars >= 20)
            || unfoundSpeakerLines >= 2
    }

    /// Fabricated-quote guard (0.4.2): when she quotes
    /// him — "你刚才说的「一般」" — the quoted words
    /// must exist in his recent messages. The 23:30
    /// test quoted a "一般" he never sent. Stricter
    /// than the transcript guard: one invented quote
    /// of ≥4 normalized characters fails, because a
    /// quote claims his exact words. Quotes found in
    /// the recent-user corpus pass; her own earlier
    /// lines do not count as his words.
    static func fabricatedQuoteFails(spoken: String,
                                     recentUserTexts: [String]) -> Bool {
        // Short quotes count too when the reply
        // attributes them to him ("你刚才说的「一般」"
        // — the 23:30 fabrication was two characters).
        let attributed = ["你刚才说", "你刚说", "你说"]
            .contains(where: { spoken.contains($0) })
        let patterns = [#"「([^」]{2,})」"#, #"“([^”]{2,})”"#, #"\"([^\"]{2,})\""#]
        var quotes: [String] = []
        let nsText = spoken as NSString
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: spoken,
                                       range: NSRange(location: 0, length: nsText.length)) {
                quotes.append(nsText.substring(with: match.range(at: 1)))
            }
        }
        guard !quotes.isEmpty else { return false }
        let corpus = recentUserTexts.map(normalizedForQuoteCheck)
            .joined(separator: "\u{1}")
        for quote in quotes {
            let normalized = normalizedForQuoteCheck(quote)
            guard normalized.count >= 4 || attributed else { continue }
            guard normalized.count >= 2 else { continue }
            if !corpus.contains(normalized) { return true }
        }
        return false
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

    /// Short input with no anchor token (0.3.2): at most 4
    /// characters and nothing for `anchorToken` to catch —
    /// "我？", "你？", "嗯", "在吗", "宝宝". These turns
    /// collapsed onto presence templates ("我在。") in the
    /// 2026-12-17 19:37 phone test, so they get the same
    /// strong-prefill treatment as anchor turns, with
    /// leads chosen by input kind (see PromptBuilder).
    static func isShortReplyInput(_ userText: String) -> Bool {
        let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.count <= 4
            && anchorToken(trimmed) == nil
    }

    /// Punctuation/space-stripped form for template checks.
    private static func strippedCore(_ text: String) -> String {
        String(text.filter { !"，。！？!?…、；：·~ \t\n\r\"'“”‘’".contains($0) })
    }

    /// One sentence that only announces presence: the "我在"
    /// family, "听见了", "你喊我名字" and their kin. A
    /// sentence carrying anything concrete (a question with
    /// content, his day, a topic) is not a template.
    private static func isTemplateSentence(_ sentence: String) -> Bool {
        let core = strippedCore(sentence)
        if core.isEmpty { return true }
        // A one/two-character sentence ("你？") carries no
        // concrete content on its own.
        if core.count <= 2 { return true }
        let templates: Set<String> = [
            "我在", "我在呢", "我在这", "我在的", "我在了",
            "听见了", "听见啦", "听见了吗", "嗯我在", "嗯我在呢",
            "你喊我名字", "你叫我名字", "喊我名字", "我就在",
            "你喊我名字我就在", "你叫一声我就在", "你叫我我就到"
        ]
        if templates.contains(core) { return true }
        if core.hasPrefix("我在"), core.count <= 8 { return true }
        if core.hasPrefix("听见"), core.count <= 8 { return true }
        return false
    }

    /// A reply with no concrete content (0.3.2): every
    /// sentence is a presence template, or the whole reply
    /// is at most 4 stripped characters. "我在，你喊我
    /// 名字。" and "听见了吗，我在这。你喊我名字，我就
    /// 在。" are thin; "哎，叫我干嘛。" and "我在呢，刚
    /// 在想你今天吃没吃好。" are not.
    static func isThinReply(_ spoken: String) -> Bool {
        let core = strippedCore(spoken)
        if core.isEmpty { return true }
        if core.count <= 4 { return true }
        let sentences = splitSentences(spoken)
            .filter { !strippedCore($0).isEmpty }
        guard !sentences.isEmpty else { return true }
        return sentences.allSatisfy(isTemplateSentence)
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

    /// Theme markers for the semantic-repeat guard
    /// (0.3.8): fine-grained subtopic phrases, defined
    /// per short kind / emoji meaning. The 21:47 test
    /// had three emoji replies in a row circling the
    /// same meta-theme ("试我 / 考我 / 皱眉") — opening
    /// dedupe cannot catch that, because the openings
    /// differ while the theme repeats. A new reply that
    /// shares a subtopic marker with the previous reply
    /// fails and retries with the next lead, whose
    /// subtopic PromptBuilder already rotated away.
    /// Markers stay phrase-specific (not broad theme
    /// words) so a 👍 chain can keep praising in fresh
    /// words ("夸我呢" → "认可收到") without failing.
    static let topicMarkers: [(topic: String, phrases: [String])] = [
        // Testing-probe meta-theme (all short kinds):
        // one topic, so "试我" after "考我" still reads
        // as the same circling theme.
        ("probe", ["试我", "考我", "查岗", "接不接得住", "接不住",
                   "接得住", "连着试", "连发了"]),
        // Thinking face 🤔 subtopics: brow-reading is
        // one subtopic ("皱眉" after "琢磨" repeats),
        // the rest rotate as distinct angles.
        ("faceRead", ["皱眉", "琢磨"]),
        ("faceStuck", ["想不通"]),
        ("faceMatter", ["有心事"]),
        ("faceAskThink", ["想什么呢", "想什么"]),
        ("faceThinkTogether", ["陪你想"]),
        // Praise 👍/👌 subtopics.
        ("praiseAsk", ["夸我", "夸奖"]),
        ("praiseOk", ["认可"]),
        ("praiseLike", ["点赞"]),
        ("praiseProud", ["得意"]),
        ("praiseRight", ["说对了", "满意了"]),
        // Surprise 😮/😲 subtopics.
        ("surpriseEyes", ["瞪大", "瞪眼"]),
        ("surpriseNews", ["听见什么消息", "出什么事", "发生什么"]),
        ("surpriseAsk", ["看见什么", "吃惊"]),
        // Eye-roll 🙄 subtopics.
        ("eyeRoll", ["白眼"]),
        ("eyeDislike", ["嫌弃"]),
        // Sleepy 😴 subtopics.
        ("sleepy", ["困了", "困成", "睁不开"]),
        ("sleepyNap", ["眯一会儿", "靠着", "想睡"]),
        // Shush 🤫 subtopics.
        ("shush", ["嘘", "小声", "别出声", "不出声"]),
        ("shushSecret", ["悄悄话", "藏了什么话"]),
        // Peek 🫣 subtopics.
        ("peek", ["偷看", "捂着脸"]),
        ("peekFace", ["露个脸", "别藏了"]),
        // Angry 😡 subtopics.
        ("angryPlay", ["陪你闹", "闹呢", "闹上了"]),
        ("angryFire", ["火气", "气成这样"]),
        ("angryCalm", ["消消气", "先消气"]),
        // Sad 😭 subtopics.
        ("sadTears", ["眼睛都湿", "眼睛湿"]),
        ("sadWho", ["谁欺负你", "欺负你了"]),
        ("sadCry", ["不哭"]),
        // Laughing 😂 subtopics.
        ("laughAsk", ["笑什么", "笑成这样"]),
        ("laughFun", ["好玩的", "好事了"]),
        // Affection 🥰 subtopics.
        ("affectionSticky", ["黏我", "这么甜"]),
        ("affectionMiss", ["想我了", "我也想你"]),
        // Generic short-turn meta-themes.
        ("tease", ["逗我", "逗你"]),
        ("countFee", ["收费陪数"]),
        ("progressRunning", ["在弄呢", "还在弄", "没卡"]),
    ]

    /// Subtopics present in a reply, by marker phrases.
    static func topics(in text: String) -> Set<String> {
        var out: Set<String> = []
        for entry in topicMarkers
        where entry.phrases.contains(where: { text.contains($0) }) {
            out.insert(entry.topic)
        }
        return out
    }

    /// Semantic-repeat guard (0.3.8): the new reply
    /// shares a subtopic marker with the previous reply
    /// — same theme in different words ("又试我呢" →
    /// "考我呢"). Retrying picks the next lead, which
    /// PromptBuilder rotated to a different subtopic.
    static func topicRepeatFails(spoken: String,
                                 previousSpoken: String) -> Bool {
        guard !spoken.isEmpty, !previousSpoken.isEmpty else { return false }
        return !topics(in: spoken).isDisjoint(with: topics(in: previousSpoken))
    }

    /// Point check (0.4.0, 先想再说): a non-short reply
    /// that never touches the checklist point — no
    /// point keyword, and fewer than two of the point's
    /// content bigrams — answered past what he said.
    /// ChatStore retries it once. Short turns skip the
    /// check: the strong prefill catches by construction
    /// and the anchor/thin guards already cover them.
    static func pointCheckFails(spoken: String,
                                keywords: [String],
                                point: String) -> Bool {
        guard !spoken.isEmpty else { return true }
        let normalized = normalizeFullwidth(spoken)
        for word in keywords where word.count >= 2 {
            if normalized.contains(normalizeFullwidth(word)) { return false }
        }
        let core = String(point.filter {
            !"的了呢啊吧吗，。！？!?…、；：·~ \t\n\r".contains($0)
        })
        let chars = Array(core)
        guard chars.count >= 4 else { return true }
        var hits = 0
        var seen = Set<String>()
        for i in 0..<(chars.count - 1) {
            let bigram = String(chars[i...(i + 1)])
            if seen.insert(bigram).inserted, spoken.contains(bigram) {
                hits += 1
            }
        }
        return hits < 2
    }

    /// Cross-turn dedupe (proxy v2.7): the new reply opens
    /// with the same 12 characters as the previous one. The
    /// phone adds the template collapses seen 2026-12-17:
    /// consecutive short-anchor replies both carrying
    /// "我在呢", and (0.3.2) consecutive short-input
    /// replies that are both thin presence templates
    /// ("我在，你喊我名字。" → "我在。"), count as
    /// repeats even when the openings differ.
    static func dedupeFails(spoken: String,
                            previousSpoken: String,
                            userText: String) -> Bool {
        guard !spoken.isEmpty, !previousSpoken.isEmpty else { return false }
        if opening12(spoken) == opening12(previousSpoken) { return true }
        let isShortTurn = anchorToken(userText) != nil
            || PromptBuilder.shortKind(for: userText) != nil
        if isShortTurn,
           spoken.contains("我在呢"), previousSpoken.contains("我在呢") {
            return true
        }
        if isShortTurn, isThinReply(spoken), isThinReply(previousSpoken) {
            return true
        }
        // Semantic repeat (0.3.8): same subtopic theme
        // as the previous reply, even with a fresh
        // opening — the 21:47 emoji chain circled
        // 试我/考我/皱眉 three replies running.
        if isShortTurn,
           topicRepeatFails(spoken: spoken, previousSpoken: previousSpoken) {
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

    /// Visible spoken text so far in a raw stream
    /// (0.3.5): think segments removed, an unclosed
    /// think segment and everything after it hidden.
    /// `startsInsideThink` is true when the prompt left
    /// the think block open (no anchor mode does since
    /// 0.3.5, but the engine measures legacy prompts
    /// honestly too). ChatStore streams this text;
    /// LlamaEngine timestamps its first non-empty
    /// appearance as the first visible token.
    static func visibleText(from emitted: String,
                            startsInsideThink: Bool) -> String {
        var text = emitted
        if startsInsideThink {
            guard let close = text.range(of: "</think>") else { return "" }
            text = String(text[close.upperBound...])
        }
        while let open = text.range(of: "<think>") {
            if let close = text.range(of: "</think>",
                                       range: open.upperBound..<text.endIndex) {
                text.removeSubrange(open.lowerBound..<close.upperBound)
            } else {
                text = String(text[..<open.lowerBound])
                break
            }
        }
        if let close = text.range(of: "</think>") {
            text = String(text[close.upperBound...])
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func looksLikeThink(_ text: String) -> Bool {
        if isMetaNarration(text) { return true }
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

    /// Keep at most `maxSentences` sentences, remove
    /// duplicate sentences anywhere, cut glued repeats
    /// ("我在我在我在"), drop self-instruction
    /// sentences. Returns "" when nothing speakable
    /// remains. Partial processing (0.4.1) raises the
    /// cap and keeps the unterminated tail: a truncated
    /// reply's tail is where "接着说" resumes from.
    static func closeSentences(_ text: String,
                               maxSentences: Int = 3,
                               keepUnterminatedTail: Bool = false) -> String {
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
            // a tail ending in a comma is a truncation, drop it —
            // unless this is a partial reply, whose tail is kept
            // and marked 未说完 instead of discarded.
            if keepUnterminatedTail || (!tail.hasSuffix("，") && !tail.hasSuffix(",")) {
                sentences.append(tail)
            }
        }

        var seen = Set<String>()
        var kept: [String] = []
        for sentence in sentences {
            let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            // Meta narration is dropped at any position and
            // any length (the 19:34 leak was a 40+ char
            // sentence starting with "他", past the old
            // 24-char leading-instruction rule).
            if metaScore(trimmed) >= 2 { continue }
            if instructionPrefixes.contains(where: { trimmed.hasPrefix($0) }),
               trimmed.count <= 24, kept.isEmpty {
                continue // leading self-instruction, never spoken
            }
            if seen.contains(trimmed) { continue }
            seen.insert(trimmed)
            kept.append(trimmed)
            if kept.count == maxSentences { break }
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
