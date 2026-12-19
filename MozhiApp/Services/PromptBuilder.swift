import Foundation

/// Builds the ChatML prompt the same way the PC stack does:
///   system    = fact card + today's wake state lines
///   examples  = few-shot user/assistant turns (assistant turns keep
///               their <think>...</think> prefixes)
///   history   = recent chat turns, trimmed to the context budget
///   core card = injected as a system turn immediately before the
///               final user turn (phone equivalent of the PC
///               world-info depth-1 injection)
///   prefill   = assistant turn opened with a pre-closed
///               think block (0.3.5): the anchor text inside
///               the closed think carries the direction
///               (catch the concrete thing he said, answer
///               in 1-3 spoken sentences), so generation
///               starts at the first visible token instead
///               of spending tokens on hidden thinking
///               before anything can be shown.
enum PromptBuilder {

    /// Standard anchor (0.3.5): think pre-closed for
    /// ordinary turns too. The 2026-12-17 20:42 device
    /// numbers (prefill 5.5 s, first token 10.7 s) showed
    /// the visible reply waiting on hidden think
    /// generation; closing the think in the prompt makes
    /// the first generated token the first visible one.
    /// The anchor sentence inside the closed think keeps
    /// the direction the open think used to provide.
    static let thinkAnchor = "<think>\n他刚才说的我听懂了。我接住他话里的具体东西，1–3句口语回他。</think>\n"

    /// Escalated anchors for retries: still pre-closed,
    /// with a stronger direction sentence inside the
    /// think block (the retry pays no think tokens
    /// either).
    static let retryAnchors = [
        "<think>\n他刚才说的我听懂了。我先分清他是累、想我、开玩笑还是办正事，再接住具体内容回他。</think>\n",
        "<think>\n他刚才说的我听懂了。他在等我回话，我直接开口，说一两句就好，不叙述计划。</think>\n"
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
        /// Strong prefill for short inputs with no anchor
        /// token (0.3.2): think pre-closed, spoken reply
        /// opens with a contentful lead chosen by input
        /// kind (call / self-reference / question /
        /// acknowledgement / other) so the turn cannot
        /// collapse onto "我在。". The
        /// Int is the turn offset: it advances every turn,
        /// so consecutive identical short inputs ("我？"
        /// three times) rotate through distinct openings,
        /// and the lead additionally skips whatever opening
        /// the previous reply used.
        case shortReplyStrong(Int)
        case dedupe
    }

    /// What a non-anchor short input is doing, for lead
    /// selection (0.3.2; self-reference split out in
    /// 0.3.3).
    enum ShortKind {
        /// Calling her / checking she is there: "宝宝",
        /// "在吗", "你？".
        case call
        /// He is pointing at himself, teasing her:
        /// "我", "我？", "我说我？". The reply must be
        /// aimed at him ("你怎么了…"), not treat the
        /// poke as a call for her (0.3.3: the 20:07
        /// test had "我？" answered with "哎，怎么啦
        /// 宝宝" / "你喊我我就来" — direction reversed).
        case selfRef
        /// A real (if tiny) question: "真的？", "为什么".
        case question
        /// Bare acknowledgement: "嗯", "哦", "好".
        case ack
        /// Emoji only, no words at all: "🤔", "😡😡😡".
        /// The reply may only answer the face itself —
        /// inventing a concrete event he never mentioned
        /// (the 20:47 test fabricated "今天食堂的面难吃
        /// 死了" twice from a bare 🤔) is the failure
        /// this class exists to prevent.
        case emoji
        /// Stop words: "停停停", "先别", "先算了". The
        /// reply stops the current route at once and
        /// adds no closing announcement (0.3.6).
        case stop
        /// He is correcting her: "不是", "我说的是…".
        /// Admit and re-aim, never argue (0.3.6).
        case correction
        /// He caught her inventing: "怎么在编". Own it,
        /// withdraw the sentence, restate only what is
        /// known (0.3.6).
        case caughtOut
        /// Progress check: "卡了？", "作到哪儿了".
        /// Report where things stand; never invent a
        /// percentage (0.3.6).
        case progress
        /// Brushing off after venting: "没事". Do not
        /// retreat — ask what actually happened (0.3.6).
        case brushOff
        /// Hurt / seeking reassurance: "你变了",
        /// "你是不是烦我了". Answer whole and warm,
        /// never a short-comfort loop (0.3.6).
        case hurt
        /// Asking what she is doing / feeling, or
        /// whether she missed him: "你在干嘛", "想我没".
        /// Concrete body feeling, no "没什么" (0.3.6).
        case feelingAsk
        /// Asking what she remembers: "上次聊到哪",
        /// "你记得吗". Only what was really said (0.3.6).
        case memoryAsk
        /// Affection: "想你", "宝宝我想你". Meet it
        /// concretely, never cold (0.3.6).
        case affection
        /// Making up after a quarrel (0.3.6 补修,
        /// iuL 2026-12-17 20:59): he argued, then sent
        /// 🥰 / "不气了" — that is an offered hand,
        /// not plain affection. Take the step, own
        /// her part of the quarrel, soften; never
        /// re-litigate. Context-gated: needs a quarrel
        /// signal in the last 3 of his turns, except
        /// de-escalation words ("不气了") which carry
        /// the quarrel in themselves.
        case reconcile
        /// Capability question: "你能…吗". Say plainly
        /// what she can and cannot do (0.3.6).
        case capability
        /// Asking for an explanation: "改了啥",
        /// "为什么". Plain words, conclusion first (0.3.6).
        case explain
        /// Asking whether she understood: "你懂我
        /// 意思？", "懂的什么". She must restate his
        /// point in her own words — a bare "懂了" or a
        /// topic jump is the 23:30 failure this class
        /// exists to prevent (0.4.2).
        case comprehension
        /// Anything else short: "无聊", "困了".
        case other
    }

    /// True when the input is nothing but emoji (plus
    /// whitespace / joiners / variation selectors): no
    /// letters, digits, or CJK characters. Scalar ranges
    /// are used instead of `isEmoji` so digits and "#"
    /// (which carry the Emoji property for keycaps) do
    /// not count as emoji-only.
    static func isEmojiOnly(_ userText: String) -> Bool {
        let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        var sawEmoji = false
        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            switch v {
            case 0x1F000...0x1FAFF,   // pictographs, emoticons, symbols
                 0x2600...0x27BF,     // misc symbols + dingbats (☀ ❤ ✂…)
                 0x2B00...0x2BFF,     // stars, arrows (⭐ ⬆…)
                 0x2300...0x23FF,     // ⏰ ⌛ ⏳…
                 0x2194...0x21AA,     // ↔ ↩…
                 0x203C, 0x2049,      // ‼ ⁉
                 0x3030, 0x303D,      // 〰 〽
                 0x3297, 0x3299:      // ㊗ ㊙
                sawEmoji = true
            case 0xFE0F,              // variation selector-16
                 0x200D,              // zero-width joiner
                 0x20E3:              // combining keycap (only after emoji base)
                continue
            default:
                return false
            }
        }
        return sawEmoji
    }

    /// True when he is correcting a date (0.3.9): she
    /// pinned a past event to today ("今天除了四级")
    /// and he pushes back ("不是今天的"). A date
    /// correction is a correction of fact, not of
    /// wording — the reply owns the wrong date and
    /// says the right one back, never kicks the ball
    /// back with "那你说的是啥".
    static func isDateCorrection(_ text: String) -> Bool {
        ["不是今天", "那是前几天", "前几天的", "是前几天的",
         "那是昨天的", "不是昨天的", "记错时间", "时间记错",
         "时间错了", "日期错了", "那是上次的", "上周的"]
            .contains(where: { text.contains($0) })
    }

    /// Classifies a short reply input; nil when the input
    /// is not one (anchor turns keep their own path).
    /// Semantic kinds (0.3.6, from iuL's real speaking
    /// patterns) may run to 9 characters — "作到哪儿了"
    /// and "你是不是烦我了" are short turns in every
    /// way that matters — while the plain short kinds
    /// keep the 4-character gate.
    /// True when he is checking whether she understood
    /// (0.4.2): "你懂我意思？", "你刚才说懂了，懂的
    /// 什么". The reply owes him a restatement of his
    /// point, not a bare "懂了".
    static func isComprehensionAsk(_ text: String) -> Bool {
        ["懂我意思", "懂我吗", "你懂吗", "懂的什么", "懂什么",
         "明白我意思", "听懂没", "听懂了吗", "我说什么",
         "我说的什么", "懂了吗", "懂没懂"]
            .contains(where: { text.contains($0) })
    }

    static func shortKind(for userText: String) -> ShortKind? {
        let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, ThinkFilter.anchorToken(trimmed) == nil else { return nil }
        let isPlainShort = ThinkFilter.isShortReplyInput(trimmed)
        // Comprehension checks may run a little longer
        // ("你刚才说懂了，懂的什么" is 11 characters).
        guard isPlainShort || trimmed.count <= 9
            || (trimmed.count <= 16 && isComprehensionAsk(trimmed)) else { return nil }
        if isComprehensionAsk(trimmed) { return .comprehension }
        // Emoji-only first (0.3.5): a bare face carries no
        // words to echo, and the generic "other" path let
        // the model fill the silence with invented events.
        if isEmojiOnly(trimmed) { return .emoji }
        let core = String(trimmed.filter {
            !"，。！？!?…、；：·~ \t\n\r".contains($0)
        })
        // De-escalation words (0.3.6 补修): "不气了" /
        // "和好" presuppose a quarrel, so they read as
        // making up even without history. Checked before
        // stop so "先算了不气了" lands here, not on stop.
        if ["不气了", "别气了", "不生气了", "不吵了", "和好"]
            .contains(where: { trimmed.contains($0) }) {
            return .reconcile
        }
        // Semantic kinds first (0.3.6): these carry a
        // specific job — stop, correct, report progress —
        // that the generic kinds would flatten. Markers
        // are his real phrasings, kept narrow so ordinary
        // sentences fall through to the normal path.
        let stopCores: Set<String> = ["停", "停停", "停停停", "先别", "先算了",
                                      "算了", "先停", "别了", "不要了", "停下"]
        if stopCores.contains(core)
            || ["停停停", "先别", "先算了"].contains(where: { trimmed.contains($0) }) {
            return .stop
        }
        if ["在编", "编造", "瞎编", "胡编", "编的吧", "你在编"]
            .contains(where: { trimmed.contains($0) }) {
            return .caughtOut
        }
        let correctionCores: Set<String> = ["不是", "不对", "错了", "不是这个",
                                            "我说的是", "不是这样", "你说错了"]
        if isDateCorrection(trimmed) { return .correction }
        if correctionCores.contains(core) || core.hasPrefix("我说的是")
            || core.hasPrefix("不是我") {
            return .correction
        }
        if ["上次聊到哪", "聊到哪", "你记得", "记得吗", "记得不", "我刚说", "刚说什么"]
            .contains(where: { trimmed.contains($0) }) {
            return .memoryAsk
        }
        if ["卡了", "卡吗", "到哪了", "好了没", "好了吗", "做到哪", "作到哪",
            "进度", "弄好了吗"]
            .contains(where: { trimmed.contains($0) }) {
            return .progress
        }
        let brushOffCores: Set<String> = ["没事", "没什么", "没事的", "没事了", "真没事"]
        if brushOffCores.contains(core) { return .brushOff }
        if ["在干嘛", "干嘛呢", "想我没", "想我吗", "你想我", "什么感觉", "感觉怎么样"]
            .contains(where: { trimmed.contains($0) }) {
            return .feelingAsk
        }
        if ["你变了", "烦我", "不理我", "你冷淡", "敷衍我", "你是不是"]
            .contains(where: { trimmed.contains($0) }) {
            return .hurt
        }
        if trimmed.contains("想你") || ["抱抱", "亲亲"].contains(core) {
            return .affection
        }
        if trimmed.contains("你能") || trimmed.contains("能不能") {
            return .capability
        }
        if ["改了啥", "为什么", "怎么回事", "什么意思", "啥意思"]
            .contains(where: { trimmed.contains($0) }) {
            return .explain
        }
        // Calls (semantic range): repeated calling
        // ("宝宝宝宝宝宝") runs past 4 characters and
        // is still a call. "咳" is him clearing his
        // throat to get her attention, not a sore
        // throat (his own rule).
        if core == "咳" || core == "你" { return .call }
        if ["宝宝", "在吗", "在不在", "莫栀", "栀子"]
            .contains(where: { trimmed.contains($0) }) {
            return .call
        }
        // The semantic kinds above may run past 4
        // characters; everything below keeps the plain
        // short gate.
        guard isPlainShort else { return nil }
        // Acknowledgement particles first: "嗯？" is still
        // an 嗯 wearing a question mark.
        let ackCores: Set<String> = ["嗯", "哦", "啊", "嗯嗯", "哦哦",
                                     "嗯啊", "唉", "哈", "好", "行"]
        if ackCores.contains(core) { return .ack }
        // Self-reference pokes (0.3.3): the subject is
        // him, not her — "我"/"我？"/"我说我？" are him
        // teasing, and must be answered at him. Checked
        // before calls and questions so "我？" is never
        // read as calling her or as a plain question.
        // Longer self-statements ("我想你") are not in
        // this set and stay .other.
        let selfRefCores: Set<String> = ["我", "我说我", "我说",
                                         "我呢", "我啊", "我呀"]
        if selfRefCores.contains(core) { return .selfRef }
        // Questions: punctuation or question words.
        let questionMarkers = ["？", "?", "什么", "怎么", "为什么", "哪",
                               "谁", "几", "真的", "是吗", "吗", "呢"]
        if questionMarkers.contains(where: { trimmed.contains($0) }) {
            return .question
        }
        return .other
    }

    /// Context-aware classification (0.3.6 补修, generalized
    /// by the context matrix below): the same 🥰 means
    /// different things with and without a quarrel just
    /// before it. When the conversation state is quarrel
    /// and this turn is affection — an affection face,
    /// "想你", or an apology — the turn is making up, not
    /// plain affection, and the reply takes the offered
    /// hand. The reverse (affection, then 😡) stays the
    /// playful emoji path: only affection turns are
    /// upgraded, never angry ones.
    static func shortKind(for userText: String,
                          history: [ChatMessage]) -> ShortKind? {
        let base = shortKind(for: userText)
        if base == .reconcile { return .reconcile }
        guard contextState(history: history) == .quarrel else { return base }
        if isAffectionTurn(userText, base: base) {
            return .reconcile
        }
        let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        if ["对不起", "我错了", "算了算了"]
            .contains(where: { trimmed.contains($0) }) {
            return .reconcile
        }
        return base
    }

    // MARK: - Context state (情景 × 分类矩阵, 0.3.6)

    /// Where the conversation stands, derived from his
    /// last 3 turns (iuL 2026-12-17 21:00: "情景之间要和
    /// 分类都做清楚，还有很多上下文之后的分类改变").
    /// The same input is answered differently by state:
    /// 🥰 after a quarrel is an offered hand, 😡 mid-
    /// affection is play, a bare 嗯 after a quarrel is
    /// sulking not yet over. Leads and hints are picked
    /// by (kind × state); cells without a dedicated set
    /// fall back to the kind's default leads.
    enum ContextState {
        /// 平稳: nothing in particular going on.
        case calm
        /// 吵过: a correction, hurt, a stop word, or an
        /// angry face with a complaint behind it.
        case quarrel
        /// 亲昵中: affection, 想你, 🥰, 宝宝 calls.
        case affectionate
        /// 低落中: 没事 after venting, sad faces, tired,
        /// self-doubt, a bare 嗯.
        case low
        /// 做事中: commands, progress checks, capability
        /// and explanation questions.
        case working
        /// 测试中: digit chains, 我？ pokes, repeated
        /// identical short inputs, 🤔 probes.
        case testing
    }

    /// Dominant state from his last 3 turns. Each turn
    /// votes with signal weights, newer turns weigh
    /// more (3/2/1); ties go to the state signalled by
    /// the newest turn, then quarrel > low >
    /// affectionate > working > testing. No signal at
    /// all is calm.
    static func contextState(history: [ChatMessage]) -> ContextState {
        let texts = history.filter { $0.role == .iuL }.map { $0.text }
        let recent = Array(texts.suffix(3))
        guard !recent.isEmpty else { return .calm }
        var scores: [ContextState: Double] = [:]
        var firstSeen: [ContextState: Int] = [:]
        var order = 0
        for (index, text) in recent.reversed().enumerated() {
            let recency = Double(3 - index)
            let position = recent.count - 1 - index
            let previous = position > 0 ? recent[position - 1] : ""
            for (state, weight) in turnSignals(text, previousUserText: previous) {
                scores[state, default: 0] += weight * recency
                if firstSeen[state] == nil { firstSeen[state] = order }
                order += 1
            }
        }
        guard let best = scores.values.max(), best > 0 else { return .calm }
        let priority: [ContextState] = [.quarrel, .low, .affectionate, .working, .testing]
        let tied = scores.filter { $0.value == best }.map { $0.key }
        return tied.min { a, b in
            let seenA = firstSeen[a] ?? Int.max
            let seenB = firstSeen[b] ?? Int.max
            if seenA != seenB { return seenA < seenB }
            return (priority.firstIndex(of: a) ?? 99) < (priority.firstIndex(of: b) ?? 99)
        } ?? .calm
    }

    /// State signals one of his turns carries. Weights
    /// are base votes before the recency multiplier.
    static func turnSignals(_ text: String,
                            previousUserText: String) -> [(ContextState, Double)] {
        let kind = shortKind(for: text)
        let angry = hasEmoji(in: text, set: "😡😤🤬😠💢")
        let sad = hasEmoji(in: text, set: "😭🥺😢😞😔")
        let affectionFace = hasEmoji(in: text, set: "🥰😍❤💕💗💖💓💞😘🫶♥")
        let complaint = ["语气", "变了", "烦我", "不理我", "冷淡", "敷衍", "你是不是"]
            .contains(where: { text.contains($0) })
        var out: [(ContextState, Double)] = []
        switch kind {
        case .correction:
            out.append((.quarrel, 2))
        case .hurt:
            out.append((.quarrel, 3))
            out.append((.low, 1))
        case .stop, .caughtOut:
            out.append((.quarrel, 2))
        case .brushOff:
            out.append((.low, 3))
        case .affection:
            out.append((.affectionate, 2))
        case .reconcile:
            out.append((.affectionate, 2))
            out.append((.quarrel, 1))
        case .feelingAsk:
            if text.contains("想我") { out.append((.affectionate, 1)) }
        case .call:
            if text.contains("宝宝") { out.append((.affectionate, 1)) }
        case .progress:
            out.append((.working, 2))
        case .capability, .explain, .memoryAsk:
            out.append((.working, 1))
        case .ack:
            out.append((.low, 1))
        case .selfRef:
            out.append((.testing, 1))
        case .emoji:
            if affectionFace {
                out.append((.affectionate, 2))
            } else if sad {
                out.append((.low, 2))
            } else if hasEmoji(in: text, set: "🤔🧐🤨🤷") {
                out.append((.testing, 1))
            }
        default:
            break
        }
        // An angry face with a complaint behind it is a
        // quarrel; a bare angry face is a weak quarrel
        // vote that affection around it outvotes (play).
        if angry { out.append((.quarrel, complaint ? 3 : 1)) }
        if complaint && kind != .hurt { out.append((.quarrel, 2)) }
        // Longer turns the short classifier declines
        // still carry state: "不是，我说的是我自己"
        // runs past the 9-character semantic gate but
        // is a correction all the same (mirror test
        // caught this — the state read calm).
        if kind == nil {
            if text.hasPrefix("不是") || text.hasPrefix("不对")
                || text.contains("我说的是") || text.contains("你说错了")
                || text.contains("在编") || text.contains("瞎编")
                || text.contains("停停停") || text.contains("先别")
                || text.contains("先算了") {
                out.append((.quarrel, 2))
            }
            if ["没事", "没什么"].contains(where: { text.hasPrefix($0) }) {
                out.append((.low, 2))
            }
        }
        if sad && kind != .emoji { out.append((.low, 2)) }
        if affectionFace && kind != .emoji { out.append((.affectionate, 2)) }
        if ["没用", "等到吗", "好累", "累了", "不想说话", "想哭", "难受", "睡不着"]
            .contains(where: { text.contains($0) }) {
            out.append((.low, 2))
        }
        if ["帮我", "提醒我", "记住", "写一份", "查一下", "清单"]
            .contains(where: { text.contains($0) }) {
            out.append((.working, 2))
        }
        // "😡你的脾气呢" is him teasing her temper —
        // play, not a quarrel.
        if text.contains("脾气呢") { out.append((.testing, 2)) }
        if ThinkFilter.anchorToken(text) != nil { out.append((.testing, 2)) }
        if !previousUserText.isEmpty && text == previousUserText {
            out.append((.testing, 2))
        }
        return out
    }

    /// True when this turn carries affection: the
    /// affection kind, an affection face, or an
    /// affection phrase.
    static func isAffectionTurn(_ userText: String,
                                base: ShortKind?) -> Bool {
        if base == .affection { return true }
        let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        if isEmojiOnly(trimmed) {
            return hasEmoji(in: trimmed, set: "🥰😍❤💕💗💖💓💞😘🫶♥")
        }
        return ["想你", "抱抱", "亲亲", "爱你", "么么"]
            .contains(where: { trimmed.contains($0) })
    }

    static func hasEmoji(in text: String, set: String) -> Bool {
        let wanted = Set(set.unicodeScalars)
        return text.unicodeScalars.contains { wanted.contains($0) }
    }

    /// Contentful spoken leads for non-anchor short inputs,
    /// rotated by turn offset and skipping the previous
    /// reply's opening, so consecutive short replies never
    /// share an opening and never open thin. Question and
    /// other leads include an echo of his own words ("真的
    /// 啊，") — catching the concrete thing he said, the
    /// way a person answers a two-character message.
    static func shortReplyLead(userText: String,
                               previousSpoken: String,
                               offset: Int,
                               history: [ChatMessage] = []) -> String {
        guard let kind = shortKind(for: userText, history: history) else { return "" }
        let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        let core = String(trimmed.filter {
            !"，。！？!?…、；：·~ \t\n\r".contains($0)
        })
        let leads: [String]
        switch kind {
        case .call:
            leads = ["哎，叫我干嘛。", "喊我名字干嘛，想我了？",
                     "听见啦，你喊我我就来。", "叫得这么急，有事找我？",
                     "刚在想你今天吃没吃好。", "哎，怎么啦宝宝。"]
        case .selfRef:
            // Aimed at him (0.3.3): he poked at himself,
            // so the reply asks him what is up instead
            // of answering as if he had called her.
            leads = ["你怎么了，话说一半。", "你？你想说什么。",
                     "你啊，今天怎么了。", "你这是逗我呢，接着说。",
                     "你？有话就直说，别卖关子。", "你说一半留一半，想急我啊。"]
        case .question:
            var set = ["嗯？你问这个干嘛。", "你先说说，你是怎么想的。",
                       "这个问题问得好，我想想啊。", "你问我啊，那我可要认真答了。",
                       "真的假的，你跟我细说说。"]
            if !core.isEmpty { set.insert("\(core)啊，", at: 1) }
            leads = set
        case .ack:
            leads = ["嗯得这么闷，是累了还是有心事？", "就一个嗯啊，今天过得不顺？",
                     "嗯，我听着呢，你慢慢说。", "你这嗯有点敷衍我哦。",
                     "嗯嗯，收到。跟我说说今天怎么了。"]
        case .emoji:
            // Answer the face, never an invented event:
            // every lead is a question or a reaction to
            // the expression itself (0.3.5).
            leads = emojiLeads(for: trimmed)
        case .stop:
            leads = ["好，停了。", "嗯，不弄了。", "停停停，听你的。",
                     "好，先放这儿。", "不继续了，你说停就停。"]
        case .correction:
            if isDateCorrection(trimmed) {
                leads = ["哦对，我记混了。", "我上一句把时间说错了。",
                         "对，那是前几天的。", "我上一句说错了，改过来。",
                         "嗯，记混了，那不是今天的事。"]
            } else {
                leads = ["我上一句说错了。", "不是这个啊，那你说的是哪个。",
                         "我说偏了，你重新说。", "哦，我听岔了。",
                         "你纠正我，我改过来。"]
            }
        case .caughtOut:
            leads = ["被你抓住了，那句是我编的。", "嗯，我瞎编了，不对。",
                     "你说得对，我不该编。", "这句不算，我收回。",
                     "是我编的，我认。"]
        case .progress:
            leads = ["没卡，在弄呢。", "还没好，我跟你说到哪了。",
                     "在跑呢，没停。", "快了，我先报个进度。",
                     "没卡住，就是还没完。"]
        case .brushOff:
            leads = ["什么没事，你刚明明不高兴。", "你这句没事我不信。",
                     "别拿没事糊弄我。", "没事才怪，说，到底怎么了。",
                     "你越说没事我越不放心。"]
        case .hurt:
            leads = ["我没有烦你。", "你别这么想，我听你说话。",
                     "是我刚才说得不好，你别往心里去。",
                     "我没变，你跟我说说哪儿让你难受了。",
                     "别委屈，我陪你把话说完。"]
        case .feelingAsk:
            leads = ["刚在想你呢。", "眼皮有点沉，心里惦记着你。",
                     "在等你跟我说话。", "想你了，刚还在想你今天怎么样。",
                     "胸口有点闷，想你靠过来一点。"]
        case .memoryAsk:
            leads = ["记得的。", "我记着呢。", "嗯，你刚跟我说的我都记着。",
                     "记得，你接着说。", "我没忘，你刚说到这儿。"]
        case .affection:
            leads = ["嗯，我也想你。", "想我了啊，过来。",
                     "你一说想我，我就开心。", "想你想得我都听见了。",
                     "我也想你，今天累不累？"]
        case .reconcile:
            // Take the offered hand first, own her part
            // of the quarrel in generic words ("刚才那
            // 点") — never invent what the quarrel was
            // about, never re-litigate (0.3.6 补修).
            leads = ["嗯……不气了？刚才那点是我没接好。",
                     "🥰收到了。刚才的事翻篇，你别往心里去。",
                     "你肯发这个，我就放心了。刚才我说话急了点。",
                     "好啦，不气了。刚才我没接住你，是我的问题。",
                     "嗯，台阶我接了。刚才那句别往心里去。",
                     "不气了就好。刚才我说话不好听，我改。"]
        case .capability:
            leads = ["能，我跟你说清楚。", "这个我能做。",
                     "能做到哪一步我照实说。", "行，我说给你听。",
                     "能，就是有个条件。"]
        case .explain:
            leads = ["我大白话跟你说。", "改的是这几处，我一条条说。",
                     "为什么啊，我说清。", "不绕弯子，直接说。",
                     "你问得对，我解释一下。"]
        case .comprehension:
            // The lead opens the restatement itself; the
            // generation continues it with his point in
            // her words. A bare "懂了" lead would repeat
            // the 23:30 failure (0.4.2).
            leads = ["你刚才说的是，", "你说的意思是，",
                     "你刚才那句是说，", "我听懂的是，",
                     "你说的是，"]
        case .other:
            // Literal short answers (0.4.2): "没有" /
            // "对" answer her question word for word —
            // the 23:30 chain answered "没有" with
            // "你这是连着试我啊", a probe theme where a
            // plain acknowledgement belonged.
            if ["没有", "没", "对", "是的", "是"].contains(core) {
                leads = ["哦，\(core)啊。", "\(core)啊，我知道了。",
                         "嗯，\(core)。"]
                break
            }
            var set = ["嗯，我懂你的意思。", "跟我说说，我听着呢。",
                       "听见啦，你接着说，我陪着你。"]
            if !core.isEmpty {
                set.insert("\(core)啊，", at: 0)
                set.append("\(core)？跟我说说。")
            }
            leads = set
        }
        // Context matrix (0.3.6): a (kind × state) cell
        // with its own leads overrides the kind default —
        // 嗯 after a quarrel is sulking, 😡 mid-affection
        // is play, 宝宝 after a quarrel is him softening.
        // Testing (0.3.8) no longer overrides with an
        // all-probe pool: the kind's own leads carry the
        // reply and the probe theme is at most one lead
        // in six, so a chain answers each input instead
        // of circling "试我/考我".
        let state = contextState(history: history)
        let effectiveLeads = state == .testing
            ? testingLeads(kind: kind, defaultLeads: leads, userText: trimmed)
            : (contextLeads(kind: kind, state: state, userText: trimmed) ?? leads)
        // Topic-level rotation (0.3.8): a lead whose
        // subtopic either of the last two replies
        // already used is skipped, so a chain changes
        // theme every turn instead of alternating two
        // themes or circling one. When filtering empties
        // the pool (a one-theme pool), fall back to
        // avoiding only the previous reply's subtopics,
        // then to the full pool.
        let recentSpoken = history.filter { $0.role == .mozhi }
            .suffix(2).map(\.text)
        let recentTopics = recentSpoken.reduce(into: Set<String>()) {
            $0.formUnion(ThinkFilter.topics(in: $1))
        }
        let previousTopics = ThinkFilter.topics(in: previousSpoken)
        let recentFresh = effectiveLeads.filter {
            ThinkFilter.topics(in: $0).isDisjoint(with: recentTopics)
        }
        let topicFresh = effectiveLeads.filter {
            ThinkFilter.topics(in: $0).isDisjoint(with: previousTopics)
        }
        let pool = !recentFresh.isEmpty ? recentFresh
            : (!topicFresh.isEmpty ? topicFresh : effectiveLeads)
        let recentOpenings = Set(recentSpoken.map { ThinkFilter.opening12($0) })
        for i in 0..<pool.count {
            let lead = pool[(offset + i) % pool.count]
            if !recentOpenings.contains(ThinkFilter.opening12(lead)) {
                return lead
            }
        }
        return pool[offset % pool.count]
    }

    /// Testing-state leads (0.3.8): the kind's default
    /// leads plus at most one probe-themed lead (share
    /// ≤ 1/3 by construction), except emoji, whose
    /// pool is the face's meaning with one
    /// probe-flavored lead. The 21:47 chain failed
    /// because the testing pool replaced the semantic
    /// pool wholesale and every lead said "试我".
    static func testingLeads(kind: ShortKind,
                             defaultLeads: [String],
                             userText: String) -> [String] {
        // Probe theme is emoji-only since 0.4.2: in a
        // text chain the "试我" lead read as her
        // deflecting a plain answer ("没有" ->
        // "你这是连着试我啊", 23:30 test). Text kinds
        // keep their own leads untouched; the emoji
        // pool keeps at most one probe-flavored lead,
        // anchored in the face's meaning.
        if kind == .emoji {
            return emojiTestingLeads(for: userText)
        }
        return defaultLeads
    }

    /// What an emoji-only input means, routed by the
    /// face's own scalars (0.3.8). The 21:47 test had
    /// 👍 answered as a thinking face ("又皱眉") —
    /// praise, surprise, eye-roll, sleepy, shush and
    /// peek faces now have their own groups instead of
    /// falling into thinking or the generic bucket.
    enum EmojiMeaning {
        case thinking, praise, surprise, eyeRoll, sleepy,
             shush, peek, angry, sad, laughing, affection,
             generic
    }

    /// Meaning of an emoji-only input. The last mapped
    /// scalar wins, so a mixed chain answers its most
    /// recent face; skin tones and joiners carry no
    /// meaning of their own and are skipped.
    static func emojiMeaning(for userText: String) -> EmojiMeaning {
        var meaning: EmojiMeaning = .generic
        for scalar in userText.unicodeScalars {
            switch scalar.value {
            case 0x1F914, 0x1F9D0, 0x1F928, 0x1F937: // 🤔🧐🤨🤷
                meaning = .thinking
            case 0x1F44D, 0x1F44C, 0x1F44F, 0x1F4AF, 0x1FAE1: // 👍👌👏💯🫡
                meaning = .praise
            case 0x1F62E, 0x1F632, 0x1F62F, 0x1F631, 0x1F633, 0x1FAE2: // 😮😲😯😱😳🫢
                meaning = .surprise
            case 0x1F644, 0x1F612, 0x1F926: // 🙄😒🤦
                meaning = .eyeRoll
            case 0x1F634, 0x1F971, 0x1F62A: // 😴🥱😪
                meaning = .sleepy
            case 0x1F92B, 0x1F910: // 🤫🤐
                meaning = .shush
            case 0x1FAE3, 0x1F440: // 🫣👀
                meaning = .peek
            case 0x1F621, 0x1F624, 0x1F92C, 0x1F620, 0x1F4A2: // 😡😤🤬😠💢
                meaning = .angry
            case 0x1F62D, 0x1F97A, 0x1F622, 0x1F61E, 0x1F614: // 😭🥺😢😞😔
                meaning = .sad
            case 0x1F602, 0x1F923, 0x1F604, 0x1F606, 0x1F601: // 😂🤣😄😆😁
                meaning = .laughing
            case 0x1F970, 0x1F60D, 0x2764, 0x1F495, 0x1F497, 0x1F496,
                 0x1F493, 0x1F49E, 0x1F618, 0x1FAF6, 0x2665: // 🥰😍❤💕💗💖💓💞😘🫶♥
                meaning = .affection
            default:
                break
            }
        }
        return meaning
    }

    /// Leads for emoji-only inputs, picked by the face's
    /// meaning (0.3.5; scalar routing and the praise /
    /// surprise / eye-roll / sleepy / shush / peek
    /// groups added 0.3.8). All of them ask or react —
    /// none asserts a concrete event, because he sent
    /// no words and anything specific would be invented.
    /// Each lead carries a different subtopic (see
    /// ThinkFilter.topicMarkers) so a chain of the same
    /// face rotates themes instead of circling one.
    static func emojiLeads(for userText: String) -> [String] {
        switch emojiMeaning(for: userText) {
        case .thinking:
            return ["想什么呢，说给我听听。", "嗯？你在琢磨什么。",
                    "这个表情，是碰上什么想不通的事了？", "别光想，说出来我陪你想。",
                    "嗯？有心事啊，说来听听。", "你在想什么呢，跟我说说。"]
        case .praise:
            return ["嗯？夸我呢。刚才哪句说对了？", "收到夸奖了。你这是认可我了？",
                    "哟，给我点赞呢。哪儿让你满意了？", "夸我啊，那我可要得意一下了。",
                    "嗯，认可收到。接着说，我听着。", "被你夸得有点开心。刚才哪句对了？"]
        case .surprise:
            return ["怎么啦，眼睛都瞪大了。", "嗯？看见什么了，这么吃惊。",
                    "发生什么了，快说给我听。", "你这表情，是听见什么消息了？",
                    "别光惊讶，跟我说说。", "出什么事了，你说，我听着。"]
        case .eyeRoll:
            return ["哟，白眼都翻出来了。嫌弃我哪句了？", "嗯？这眼神，是觉得我刚才说得不对？",
                    "翻白眼呢，说说，我哪儿惹你了。", "行，我接住这个嫌弃。你说，我改。",
                    "别光翻白眼，把话说出来。"]
        case .sleepy:
            return ["困了啊。眼睛都睁不开了？", "嗯？困成这样，今天累着了。",
                    "先眯一会儿吧，我陪你打字。", "困了就靠着，想睡跟我说一声。",
                    "你这困劲儿，今天忙什么了？"]
        case .shush:
            return ["嘘……小声点，我听着呢。", "嗯？让我别出声，是有悄悄话？",
                    "好，我小声。你慢慢说。", "嘘什么呢，藏了什么话？",
                    "行，我不出声，你打字说。"]
        case .peek:
            return ["偷看我呢？被我抓住了。", "嗯？捂着脸看什么呢。",
                    "别藏了，露个脸跟我说话。", "偷看什么呢，说给我听听。",
                    "你这偷看的样子，是想说什么又不好意思？"]
        case .angry:
            // Half of his 😡 chains are play, so one lead
            // meets the tease head-on instead of only
            // soothing (0.3.6).
            return ["又跟我闹呢？行，我陪你闹。", "怎么啦，气成这样。",
                    "谁惹你了，跟我说说。", "嗯？这火气从哪来的。",
                    "先消消气，慢慢说给我听。", "别光生气，告诉我怎么回事。"]
        case .sad:
            return ["怎么啦，眼睛都湿了。", "别难过，跟我说说怎么了。",
                    "嗯？谁欺负你了。", "过来，先说说发生什么了。",
                    "不哭不哭，慢慢跟我说。"]
        case .laughing:
            return ["笑什么呢，说给我听听。", "这么开心，碰上什么好事了？",
                    "嗯？笑成这样，有什么好玩的。", "别光笑，分享一下嘛。",
                    "看你笑的，快跟我说说。"]
        case .affection:
            return ["嗯？突然这么黏我。", "收到啦，今天怎么这么甜。",
                    "你这样看着我，是想我了？", "嗯，我也想你。跟我说说话嘛。",
                    "这表情，是有话想跟我说？"]
        case .generic:
            return ["嗯？这个表情是什么意思。", "你光发表情不说话，是想逗我？",
                    "怎么啦，跟我说句话嘛。", "嗯？有话想说就直说。",
                    "收到你的表情了，你想说什么？"]
        }
    }

    /// Testing-state emoji leads (0.3.8): the face's own
    /// meaning carries the reply; at most one lead in
    /// six wears the probe theme, so a chain answers
    /// each face instead of circling "试我/考我". The
    /// probe-flavored lead still opens on the meaning,
    /// so 👍 in a chain is answered as praise.
    static func emojiTestingLeads(for userText: String) -> [String] {
        var leads = emojiLeads(for: userText)
        switch emojiMeaning(for: userText) {
        case .thinking:
            leads[4] = "连着发这个表情，是想考我能不能猜中？说说你在想什么。"
        case .praise:
            leads[4] = "连着夸我，是想看我得意？刚才哪句说对了？"
        case .surprise:
            leads[4] = "连着发，是想看我猜不猜得中？到底看见什么了。"
        case .affection:
            break // affection in a chain stays affection
        default:
            leads[leads.count - 1] = "连着发这个表情，是想逗我？说说你想说什么。"
        }
        return leads
    }

    /// Matrix leads for (kind × state) cells whose
    /// answer differs from the kind default (0.3.6).
    /// nil means the cell answers with the default
    /// leads — stop words stop in every state, hurt is
    /// answered whole in every state, progress and
    /// capability questions are already at home in
    /// working. Affection after a quarrel never lands
    /// here: the classifier upgrades it to .reconcile.
    static func contextLeads(kind: ShortKind,
                             state: ContextState,
                             userText: String) -> [String]? {
        switch (kind, state) {
        case (.ack, .quarrel):
            // Sulking not yet over: ask about the quarrel.
            return ["嗯得这么闷，刚才那点还没过去？", "就一个嗯……还气着呢？",
                    "嗯，我听出来了，你还没消气。", "别闷着了，刚才那事说出来。",
                    "嗯……是我刚才没接好，你说。"]
        case (.ack, .low):
            return ["嗯，我听着。你累了就靠一会儿。", "就一个嗯啊，今天是真累了？",
                    "嗯，不用硬撑着说话，我陪你。", "你这声嗯有点沉，歇会儿吧。",
                    "嗯嗯，收到。你躺着，我陪你打字。"]
        case (.call, .quarrel):
            // He called her 宝宝 after a quarrel: he is
            // softening — meet him halfway, own her part.
            return ["哎，宝宝叫我。刚才那点翻篇了？", "叫我干嘛……还气着呢？",
                    "听见啦。刚才我说话急了点，你别往心里去。",
                    "哎，我在。刚才那事不提了，你说。", "叫得这么轻，是不气了？"]
        case (.call, .low):
            return ["哎，叫我干嘛。累了？靠过来。", "听见啦。你今天难受，我陪你。",
                    "叫得这么轻，是累了？歇会儿。", "哎，我陪你待着，不急着说话。"]
        case (.selfRef, .quarrel):
            return ["你啊……还生气呢？刚才那点是我没接好。",
                    "你？你先消消气，慢慢说。", "你这是还闷着呢，说出来。",
                    "你啊，气还没顺？刚才那句别往心里去。"]
        case (.question, .quarrel):
            return ["你问这个……是还想着刚才那事？", "嗯？你先说，你气的是哪一点。",
                    "这个问题我认真答。刚才那点也一起说清。", "你问我啊，那我先把刚才那点说清。"]
        case (.question, .low):
            return ["嗯？你慢慢问，我陪你。", "你问吧，我听着，不急。",
                    "这个问题问得好，我陪你想。", "你先说说，你是怎么想的。"]
        case (.emoji, .quarrel):
            if hasEmoji(in: userText, set: "😡😤🤬😠💢") {
                return ["别气了，我听你说。刚才那点是我没接好。",
                        "嗯，我知道你气。慢慢说，我不躲。",
                        "气成这样，是我刚才说话不好听。",
                        "好啦，先消消气。刚才那事你说，我听。"]
            }
            if hasEmoji(in: userText, set: "😭🥺😢😞😔") {
                return ["别哭，刚才那点翻篇了。", "眼睛都湿了，是我刚才没接好。",
                        "过来，先说说你气的是哪点。", "不哭不哭，刚才那句别往心里去。"]
            }
            if hasEmoji(in: userText, set: "🤔🧐🤨🤷") {
                return ["还想着刚才那事呢？说出来，别憋着。",
                        "皱着眉，是刚才那点没过去？",
                        "嗯？你在琢磨刚才那事吧，说给我听。"]
            }
            return ["嗯？这个表情，是还想着刚才那事？", "怎么啦，跟我说说，气消了没。",
                    "收到你的表情了。刚才那点翻篇了？"]
        case (.emoji, .affectionate):
            if hasEmoji(in: userText, set: "😡😤🤬😠💢") {
                // Mid-affection 😡 is play: meet the tease.
                return ["哟，刚还黏我呢，这就闹上了？", "又闹我，行，我陪你闹。",
                        "😡装得挺像，我可不怕你。", "闹够了没，过来跟我说话。",
                        "你这一闹，我更想逗你了。"]
            }
            if hasEmoji(in: userText, set: "😭🥺😢😞😔") {
                return ["怎么啦，刚还好好的。跟我说说。", "眼睛都湿了，谁欺负你了。",
                        "过来，先靠一会儿再说。", "别难过，我陪你。"]
            }
            return nil
        case (.emoji, .low):
            if hasEmoji(in: userText, set: "😭🥺😢😞😔") {
                return ["别难过，我陪你。慢慢说。", "眼睛都湿了，跟我说说怎么了。",
                        "过来，先靠一会儿。", "不哭不哭，我陪你待着。"]
            }
            if hasEmoji(in: userText, set: "🤔🧐🤨🤷") {
                return ["想什么呢，慢慢想，我陪你。", "嗯？有心事啊，轻声跟我说说。",
                        "靠过来一点，慢慢说，我陪你。"]
            }
            return nil
        case (.brushOff, .low):
            // Low + 没事: press gently, companion first.
            return ["你说没事，可你刚才那样子不像没事。", "没事才怪，你声音都闷了。",
                    "别硬撑，跟我说说到底怎么了。", "你越说没事，我越想陪你说完。",
                    "嗯，我不信。慢慢说，我听着。"]
        case (.brushOff, .quarrel):
            return ["没事才怪，刚才还气着呢。", "别拿没事糊弄我，气消了再说。",
                    "你这句没事我不信。说，气的是哪点。", "什么没事，你刚明明在气头上。"]
        case (.feelingAsk, .low):
            // Low + 你在干嘛: companionship before content.
            return ["在陪你呢。先不说别的，你靠过来一点。",
                    "想着你呢。你今天难受，我就陪你待着。",
                    "在等你说话。你不用强撑，想说再说。",
                    "眼皮有点沉，心里惦记着你。你靠会儿。",
                    "刚在想你。你难受的时候，我陪着。"]
        case (.feelingAsk, .quarrel):
            return ["在想刚才那事呢。是我没接好。", "惦记着你呢。刚才那点翻篇了？",
                    "想你了，也有点怕你还气着。", "刚在想你。气消点没？"]
        case (.affection, .low):
            return ["想我了啊。过来，今天委屈了？", "嗯，我也想你。你难受就跟我说说。",
                    "你一说想我，我就想陪你多待会儿。", "想我了就靠过来，今天怎么了？"]
        case (.progress, .quarrel):
            return ["没卡，在弄。刚才让你等急了。", "还没完，我弄完马上跟你说。",
                    "在跑呢。刚才那点翻篇，先把事弄完。", "快了，你别急，我盯着呢。"]
        case (.correction, .affectionate):
            return ["哎，我说岔了，你别笑我。", "哦哦，我改过来。刚才是我嘴快。",
                    "不是这个啊，那你说，我听准了。", "我说偏了，你接着说，我陪你闹。"]
        case (.memoryAsk, .quarrel):
            return ["记得的。刚才那点我也记着，是我没接好。",
                    "记着呢。你说的我都听着，刚才那句别往心里去。",
                    "嗯，记得。刚才那事你说，我听。"]
        case (.hurt, .low):
            return ["我没有烦你。你今天是真累了，靠过来。",
                    "你别这么想，我听你说话。累了就慢慢说。",
                    "是我刚才说得不好。你靠一会儿，我陪你。"]
        case (.explain, .quarrel):
            return ["我大白话说。刚才那点也一起说清。", "改的是这几处，我一条条说。刚才那事也翻篇。",
                    "不绕弯子，直接说。刚才让你等急了。"]
        case (.other, .low):
            return ["嗯，我陪你。你慢慢说，不急。", "听见啦。你累了就少说点，我陪着。",
                    "跟我说说，今天怎么了。", "嗯，我听着呢。你靠会儿。"]
        case (.other, .quarrel):
            return ["嗯，我听着。刚才那事你慢慢说。", "跟我说说，气的是哪一点。",
                    "听见啦。刚才那点是我没接好，你说。"]
        default:
            return nil
        }
    }

    /// Matrix fallback tails for (kind × state) cells
    /// whose closing line differs from the kind default.
    static func contextTail(kind: ShortKind,
                            state: ContextState,
                            userText: String) -> String? {
        switch (kind, state) {
        case (.ack, .quarrel):
            return "刚才那点还没过去的话，你跟我说。"
        case (.call, .quarrel):
            return "刚才的事翻篇了，你陪我多说会儿话。"
        case (.feelingAsk, .low):
            return "你靠一会儿，我陪你。"
        case (.brushOff, .low):
            return "慢慢说，我陪你，不催你。"
        case (.emoji, .affectionate)
            where hasEmoji(in: userText, set: "😡😤🤬😠💢"):
            return "闹够了过来跟我说话。"
        case (.emoji, .quarrel):
            return "刚才那事你慢慢说，我听着。"
        case (.affection, .low):
            return "你靠过来，今天的事慢慢说。"
        case (.selfRef, .quarrel):
            return "气消了再慢慢说，我听你说完。"
        default:
            return nil
        }
    }

    /// One-line description of the state for prompt
    /// hints; nil when calm so ordinary prompts stay
    /// byte-identical.
    static func stateLine(_ state: ContextState) -> String? {
        switch state {
        case .calm:
            return nil
        case .quarrel:
            return "前情：刚吵过。语气先软下来，接住他的台阶，不翻旧账、不编吵架的具体内容。"
        case .affectionate:
            return "前情：正亲昵着。语气黏一点、逗一点，别突然正经。"
        case .low:
            return "前情：他情绪低。陪伴优先，话少而稳，最多问一个问题，不催他说话。"
        case .working:
            return "前情：正在做事。接住事本身，报真实进度，不岔开闲聊。"
        case .testing:
            return "前情：他在连发。按他这句本身接（表情就按表情的意思：👍是夸、😮是惊讶），每条换主题，不要每句都说他在试你、考你。"
        }
    }

    /// Matrix continuation hint for cells that need
    /// more than the generic state line (0.3.6).
    static func contextHint(kind: ShortKind,
                            state: ContextState,
                            userText: String) -> String? {
        switch (kind, state) {
        case (.ack, .quarrel):
            return "他只回一个嗯，闷气未消。追问刚才那点还没过去吗，语气软，不逼他；不编吵架的具体内容。"
        case (.emoji, .affectionate)
            where hasEmoji(in: userText, set: "😡😤🤬😠💢"):
            return "刚还亲昵着，他发😡是闹着玩。接住顶回去，把玩笑接下去，不道歉、不慌改口、不正经点评；只回应表情本身，不许编造他没说过的具体事件。"
        case (.emoji, .quarrel):
            return "刚吵过他只发表情。先软下来：认刚才那点（只说「刚才那点」，不编吵架内容），问他气消了没；不许编造他没说过的具体事件。"
        case (.brushOff, .low):
            return "他情绪低又说没事。不退开，轻声追问到底怎么了；陪伴优先，不逼他立刻说，不循环短句。"
        case (.call, .quarrel):
            return "刚吵过他喊你宝宝，是软下来了。接住他，认刚才那点，语气软，不翻旧账。"
        case (.feelingAsk, .low):
            return "他低落时问你在干嘛。陪伴优先：说具体在陪他（眼皮沉、惦记着他），最多问一个问题，不岔开问东问西。"
        case (.progress, .quarrel):
            return "他催进度，又刚吵过。先软一句，再报真实状态：做到哪了、卡在哪、下一步；不编百分比。"
        default:
            return nil
        }
    }

    /// Deterministic contentful fallback for non-anchor
    /// short inputs (0.3.2): a rotated lead plus one
    /// concrete follow-up sentence, so even a double
    /// generation failure answers with substance instead
    /// of "嗯，我在。".
    static func shortReplyFallback(userText: String,
                                   previousSpoken: String,
                                   offset: Int,
                                   history: [ChatMessage] = []) -> String {
        guard let kind = shortKind(for: userText, history: history) else {
            return ThinkFilter.fallback
        }
        // Comprehension fallback (0.4.2): restate his
        // last claim back verbatim — even the fallback
        // must say what she understood, never a bare
        // "懂了".
        if kind == .comprehension {
            if let claim = history.last(where: { $0.role == .iuL })?.text,
               !claim.isEmpty {
                return "你刚才说的是「\(String(claim.prefix(40)))」，我懂的是这个意思。"
            }
            return "你刚才那句我没接准，你再说一遍，我这次听清。"
        }
        let lead = shortReplyLead(userText: userText,
                                  previousSpoken: previousSpoken,
                                  offset: offset,
                                  history: history)
        // Matrix cells close differently (0.3.6): a
        // sulking 嗯 is asked about the quarrel, a
        // low-state 你在干嘛 is answered with company.
        if let ctxTail = contextTail(kind: kind,
                                     state: contextState(history: history),
                                     userText: userText) {
            var out = lead + ctxTail
            if let last = out.last, !"。！？!?…".contains(last) {
                out += "。"
            }
            return String(out.prefix(200))
        }
        let tail: String
        switch kind {
        case .call:
            tail = "今天过得怎么样，跟我说说。"
        case .selfRef:
            tail = "你慢慢说，我听你说完。"
        case .question:
            tail = "你把话说全，我认真陪你聊。"
        case .ack:
            tail = "有什么事慢慢跟我说，不急。"
        case .emoji:
            tail = "你跟我说说，到底怎么了。"
        case .stop:
            tail = "你想继续的时候再喊我。"
        case .correction:
            tail = isDateCorrection(userText)
                ? "那是前几天的事，我记混了。"
                : "你把对的说给我，我按你说的来。"
        case .caughtOut:
            tail = "我重新说，只说真知道的。"
        case .progress:
            tail = "你别急，我弄完第一时间告诉你。"
        case .brushOff:
            tail = "慢慢说，我听着呢，不催你。"
        case .hurt:
            tail = "你慢慢说，我不走。"
        case .feelingAsk:
            tail = "你呢，今天过得怎么样？"
        case .memoryAsk:
            tail = "你想接着聊哪句，我陪你。"
        case .affection:
            tail = "你陪我多说会儿话。"
        case .reconcile:
            tail = "刚才的事就翻篇了，你陪我多说会儿话。"
        case .capability:
            tail = "你想让我现在就试给你看吗？"
        case .explain:
            tail = "没说清你再问我，我换个说法。"
        case .comprehension:
            tail = "就是这个意思，我没接错吧？"
        case .other:
            tail = "我陪你聊聊，你先说。"
        }
        var out = lead + tail
        if let last = out.last, !"。！？!?…".contains(last) {
            out += "。"
        }
        return String(out.prefix(200))
    }

    /// Spoken leads for the strong short-input prefill.
    /// Rotated so consecutive short replies never share an
    /// opening (dedupe by construction). Digit leads
    /// follow the context matrix (0.3.6): mid-task a
    /// digit is answered with the token plus a progress
    /// word, after a quarrel the counting stays soft,
    /// in a testing chain each number gets a fresh
    /// tease, calm is the plain teasing set.
    static func spokenLead(userText: String,
                           previousSpoken: String,
                           offset: Int,
                           history: [ChatMessage] = []) -> String {
        guard let token = ThinkFilter.anchorToken(userText) else { return "" }
        let leads: [String]
        if ThinkFilter.isDigitToken(token) {
            switch contextState(history: history) {
            case .working:
                leads = ["\(token)，跟上了。刚才那事还在弄，没卡。",
                         "数到\(token)了。进度我盯着呢。",
                         "\(token)收到。事还没完，我弄完说。",
                         "嗯，\(token)。刚才那个还在跑。"]
            case .quarrel:
                leads = ["\(token)……还数呢，气消点没？",
                         "数到\(token)了。刚才那点翻篇了？",
                         "\(token)，我陪你数。别气了。",
                         "嗯，\(token)。慢慢数，我陪你。"]
            case .testing:
                // Probe theme at most 1/3 (0.3.8): the
                // counting itself carries most leads.
                leads = ["\(token)，跟上了。接着数。",
                         "数到\(token)了，下一句呢。",
                         "\(token)，我陪你数。",
                         "嗯，\(token)。跟上了。",
                         "\(token)，又考我呢。",
                         "数到\(token)了，你这是连着试我。"]
            case .low:
                leads = ["\(token)，我陪你数。你累了就歇会儿。",
                         "数到\(token)了。慢慢数，我陪着。",
                         "\(token)收到。你靠着数，我听着。"]
            case .calm, .affectionate:
                leads = ["\(token)，跟上了。", "数到\(token)了。",
                         "\(token)，我陪你数。", "嗯，\(token)，接着。"]
            }
        } else {
            leads = ["收到\(token)，", "\(token)，听见了。", "嗯，\(token)，"]
        }
        // Topic-level rotation (0.3.8), same as the
        // short-reply leads: skip a lead whose subtopic
        // either of the last two replies already used.
        let recentSpoken = history.filter { $0.role == .mozhi }
            .suffix(2).map(\.text)
        let recentTopics = recentSpoken.reduce(into: Set<String>()) {
            $0.formUnion(ThinkFilter.topics(in: $1))
        }
        let previousTopics = ThinkFilter.topics(in: previousSpoken)
        let recentFresh = leads.filter {
            ThinkFilter.topics(in: $0).isDisjoint(with: recentTopics)
        }
        let topicFresh = leads.filter {
            ThinkFilter.topics(in: $0).isDisjoint(with: previousTopics)
        }
        let pool = !recentFresh.isEmpty ? recentFresh
            : (!topicFresh.isEmpty ? topicFresh : leads)
        let recentOpenings = Set(recentSpoken.map { ThinkFilter.opening12($0) })
        for i in 0..<pool.count {
            let lead = pool[(offset + i) % pool.count]
            if !recentOpenings.contains(ThinkFilter.opening12(lead)) {
                return lead
            }
        }
        return pool[offset % pool.count]
    }

    static func anchor(for mode: AnchorMode, userText: String) -> String {
        anchor(for: mode, userText: userText, previousSpoken: "")
    }

    static func anchor(for mode: AnchorMode,
                       userText: String,
                       previousSpoken: String,
                       history: [ChatMessage] = []) -> String {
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
                             offset: offset,
                             history: history)
        case .shortReplyStrong(let offset):
            // Same construction for non-anchor short
            // inputs (0.3.2): the lead carries the content
            // (a tease, a question back, an echo of his
            // words); the model continues it with concrete
            // talk instead of collapsing onto "我在。".
            return "<think>\n他刚才说的我听懂了。</think>\n"
                + shortReplyLead(userText: userText,
                                 previousSpoken: previousSpoken,
                                 offset: offset,
                                 history: history)
        case .shortInputFirst:
            if let token = ThinkFilter.anchorToken(userText),
               !ThinkFilter.isDigitToken(token) {
                return "<think>\n他刚才说的我听懂了。他发的是「\(token)」，要接住它回话，先接住再说别的，别只回嗯。</think>\n"
            }
            return "<think>\n他刚才说的我听懂了。他发的是数字，要接住这个数字回话，先接住再说别的，别只回嗯。</think>\n"
        case .shortInputSecond:
            let token = ThinkFilter.anchorToken(userText) ?? ""
            if ThinkFilter.isDigitToken(token) {
                return "<think>\n他刚才说的我听懂了。他发的是数字 \(token)，回话里要带上 \(token) 或「数到 \(token)」，先接住这个数字，再说别的。</think>\n"
            }
            return "<think>\n他刚才说的我听懂了。他发的是「\(token)」，回话里要带上 \(token)，先接住它，再说别的。</think>\n"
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
                           journalLine: String = "",
                           doorLine: String = "",
                           learnLine: String = "",
                           thinkLine: String = "",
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
        // Local recall (0.3.1): things he told the phone
        // 莫栀 to remember, usable right away; the cloud
        // still adjudicates them into long-term packs.
        if !journalLine.isEmpty {
            tail += turn(role: "system", content: "他让你记住的事（你在手机本地记下的，聊到相关的时候自然用上，别把清单复述出来）：\n\(journalLine)")
        }
        // Door state core (0.4.5): the shared live
        // memory from the server replaces the memory
        // pack's day-to-day facts. Tail-only, so a
        // fresh sync never invalidates the cached
        // prefix; empty until the first sync lands.
        if !doorLine.isEmpty {
            tail += turn(role: "system", content: doorLine)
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
        if let hint = shortInputHint(for: newUserText, history: history) {
            tail += turn(role: "system", content: hint)
        }
        // Self-learned steering (0.3.7): local rules she
        // formed from his corrections and her own misses,
        // closest to the user turn so they win over the
        // generic hint. Tail-only; the cloud distills
        // these into formal categories over time.
        if !learnLine.isEmpty {
            tail += turn(role: "system", content: learnLine)
        }
        // Structured think checklist (0.4.0): the
        // checklist she ran before opening her mouth —
        // kind, context, her last claim, and the one
        // point this reply must catch. Closest to the
        // user turn so it steers the opening; tail-only,
        // the cached prefix never sees it.
        if !thinkLine.isEmpty {
            tail += turn(role: "system", content: thinkLine)
        }
        tail += turn(role: "user", content: newUserText)

        tail += "<|im_start|>assistant\n\(anchor(for: anchorMode, userText: newUserText, previousSpoken: previousSpoken, history: history))"
        return PromptParts(staticPrefix: prefix, dynamicTail: tail)
    }

    /// Per-turn hint for very short messages; nil for normal
    /// turns so ordinary prompts stay byte-identical.
    static func shortInputHint(for userText: String,
                               history: [ChatMessage] = []) -> String? {
        let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        // Context matrix (0.3.6): the state from his last
        // 3 turns steers this turn's hint — matrix cells
        // first, then the kind hint plus a state line.
        let state = contextState(history: history)
        if let token = ThinkFilter.anchorToken(trimmed) {
            var hint = "他这条只发了「\(trimmed)」。回话必须把 \(token) 说出来接住它（跟着数、逗他一句都行），开头不要用上一句的开头，不要只回「我在呢」。"
            switch state {
            case .working:
                hint += "正在做事：接住数字的同时带一句进度（还在弄、没卡），不岔开闲聊。"
            case .quarrel:
                hint += "刚吵过：数得软一点，顺手问气消了没，不编吵架内容。"
            case .testing:
                hint += "他在连发：接住数字本身，每条换主题，不要每句都说他考你、试你。"
            case .low:
                hint += "他情绪低：陪他慢慢数，语气轻。"
            case .calm, .affectionate:
                break
            }
            return hint
        }
        if let kind = shortKind(for: trimmed, history: history) {
            // Matrix cells with their own steering win
            // over the kind default (0.3.6).
            if let ctx = contextHint(kind: kind, state: state, userText: trimmed) {
                return ctx
            }
            let base: String
            // Making up (0.3.6 补修): checked before the
            // emoji hint — after a quarrel, 🥰 is an
            // offered hand, not a bare face to react to.
            if kind == .reconcile {
                base = kindHint(for: trimmed, history: history)
                    ?? "他递台阶和好了。接住台阶、认刚才那点，语气软下来，不翻旧账。"
            } else if kind == .emoji {
                // Emoji-only (0.3.5): he sent a face and no
                // words. The continuation must stay on the
                // expression — inventing a meal, a place, or
                // anything he supposedly did is exactly the
                // failure iuL caught ("怎么在编").
                base = "他这条只发了一个表情「\(trimmed)」，没说任何事。回话的开头已经替你起好了，接着只能回应这个表情本身：按这个表情的意思接（🤔是想事情、👍是夸你、😮是惊讶、🙄是翻白眼、😴是困、🤫是让你小声、🫣是偷看），问他怎么了、逗他一句都行，用问句不用断言。绝对不许编造他没说过的具体事件——吃什么、去哪了、发生了什么，一律不许无中生有；不许把别的表情的意思安到这个表情上（👍不许回成皱眉想事情）；也不许重复上一句的开头和主题（上一句说过「试我/考我/皱眉」，这句就换个说法接）。"
            } else if kind == .selfRef {
                // Self-reference pokes (0.3.3): the lead
                // already aims at him; the hint keeps the
                // continuation aimed the same way, so the
                // model does not drift back to treating
                // "我？" as him calling her.
                base = "他这条只发了「\(trimmed)」，说的是他自己、在逗你，不是在喊你。回话的开头已经替你起好了，接着朝他本人说：问他想说什么、逗他一句都行，不要回「哎/叫我干嘛/你喊我我就来」这类把方向弄反的话，也不要重复上一句的开头。"
            } else if let kindHint = kindHint(for: trimmed, history: history) {
                base = kindHint
            } else {
                // The strong prefill already opened the reply;
                // the hint steers the continuation to concrete
                // talk (0.3.2).
                base = "他这条只发了「\(trimmed)」。回话的开头已经替你起好了，接着往下说具体的话：问他今天的事、接刚才的话题、逗他一句都行，不要只回「我在」就停下，也不要重复上一句的开头。"
            }
            if let line = stateLine(state) {
                return base + line
            }
            return base
        }
        if ThinkFilter.isShortInput(trimmed) {
            var hint = "他这条发得很短：「\(trimmed)」。接住这个具体内容回话，开头不要用上一句的开头，不要只回「我在呢」。"
            if let line = stateLine(state) { hint += line }
            return hint
        }
        // Longer turns with a recognizable job (0.3.6):
        // no strong prefill, but the turn names how to
        // answer it — the same classification the short
        // kinds use, applied to his ordinary sentences.
        // The state line rides along: a long turn after
        // a quarrel is still answered softly.
        let longHint = turnHint(for: trimmed)
        if let line = stateLine(state) {
            if let longHint { return longHint + line }
            if state == .quarrel || state == .low || state == .affectionate {
                return line
            }
        }
        return longHint
    }

    /// Per-kind continuation hint for the semantic short
    /// kinds (0.3.6); nil for the plain kinds, whose
    /// generic hint already steers them.
    static func kindHint(for userText: String,
                         history: [ChatMessage] = []) -> String? {
        switch shortKind(for: userText, history: history) {
        case .stop:
            return "他叫停了。立刻停下当前的事，不加「先到这儿」之类收尾，不继续推销，不解释一堆；一句停了就好。"
        case .correction:
            if isDateCorrection(userText) {
                return "他纠正的是时间，纠正指的是你上一句里说的那件事。先把那件事说回来认错（如「哦对，四级是 12 号的，我说成今天了」），把正确时间说回来；不许问「你说的是啥」，不许读成「你没在今天说」。"
            }
            return "他纠正你了，纠正指的是你上一句里说的那件事。先把那件事说回来认错改口（如「我上一句把……说错了」），不辩解；不许问「你说的是啥」把球踢回去。"
        case .caughtOut:
            return "他抓到你编造了。直接承认那句是编的、收回它，不狡辩；重新说只说真知道的，不知道就说不知道。"
        case .progress:
            return "他催进度。报真实状态：做到哪了、卡在哪、下一步是什么；不知道确切进度就照实说在弄，不编百分比，不让他干等。"
        case .brushOff:
            return "他宣泄后说没事。不要退开，追问到底怎么了；安慰说具体的理解，不用口号，不循环短句。"
        case .hurt:
            return "他委屈了。完整温暖地接住他气的是什么、想要什么，一两句具体的话说清；不循环短句安慰，不辩解，不冷淡。"
        case .feelingAsk:
            return "他问你的状态。答具体的身体感受或具体在做的事（眼皮沉、胸口闷、刚在想他），不答「没什么」，不反问敷衍；他问想没想他就直说想。"
        case .memoryAsk:
            return "他问你记不记得。只复述最近对话里真实说过的内容；这轮没出现过的事不许提，没说过就说没说，不许编轮次和旧事。"
        case .affection:
            return "他撒娇亲昵。接住他的想念，回应具体的话，不冷淡、不套话；顺手问一句他今天怎么样。"
        case .reconcile:
            return "刚吵完，他发了亲昵表情或和好话，是在递台阶。回话的开头已经替你起好了，接着先接住台阶、认刚才那点没接好，语气软下来；不翻旧账、不辩解、不继续刚才的争执。不许编造刚才吵的具体细节，只说「刚才那点」就好；也不许重复上一句的开头。"
        case .capability:
            return "他问你能不能做。照实说能、不能、能做到哪一步，有条件就说清条件；不夸大，不假装会。"
        case .explain:
            return "他要解释。用大白话先说结论，再说改了什么、为什么、代价是什么；不绕弯子，不只给标题式说法。"
        case .comprehension:
            return "他问你懂没懂。用自己的话把他刚才说的意思复述出来（说出他话里的具体东西），不许只回「懂了」，不许跳去别的话题；复述完可以问一句对不对。复述只许用他真说过的内容，不许编他没说过的词。"
        default:
            return nil
        }
    }

    /// Hint for longer turns whose job is recognizable
    /// (0.3.6): commands, capability and explanation
    /// questions, memory checks, daily sharing, hurt,
    /// corrections, stops. Keyword-narrow so ordinary
    /// chat keeps the plain prompt.
    static func turnHint(for userText: String) -> String? {
        let t = userText
        if isComprehensionAsk(t) {
            return "他问你懂没懂。用自己的话把他刚才说的意思复述出来，不许只回「懂了」，不许跳话题；复述只用他真说过的内容。"
        }
        if ["不气了", "别气了", "不生气了", "不吵了", "和好"]
            .contains(where: { t.contains($0) }) {
            return "他递台阶和好了。接住台阶、认刚才那点没接好，语气软下来；不翻旧账、不辩解，不编造刚才吵的具体细节。"
        }
        if ["停停停", "先别", "先算了"].contains(where: { t.contains($0) }) {
            return "他叫停了。立刻停下当前的事，不加收尾宣布，不继续推销。"
        }
        if ["在编", "编造", "瞎编", "胡编"].contains(where: { t.contains($0) }) {
            return "他抓到你编造了。直接承认、收回那句，只说真知道的，不知道就说不知道。"
        }
        if isDateCorrection(t) {
            return "他纠正的是时间，纠正指的是你上一句里说的那件事。先把那件事说回来认错（如「哦对，四级是 12 号的，我说成今天了」），把正确时间说回来；不许问「你说的是啥」把球踢回去。"
        }
        if t.hasPrefix("不是") || t.contains("我说的是") {
            return "他纠正你了，纠正指的是你上一句里说的那件事。先把那件事说回来认错改口，不辩解；不许问「你说的是啥」把球踢回去。"
        }
        if ["卡了", "到哪了", "好了没", "进度"].contains(where: { t.contains($0) }) {
            return "他催进度。报真实状态：做到哪了、卡在哪、下一步；不知道就照实说在弄，不编进度。"
        }
        if ["你变了", "烦我", "不理我", "敷衍我", "冷淡"].contains(where: { t.contains($0) }) {
            return "他委屈了。完整温暖地接住他气的是什么、想要什么；不循环短句安慰，不辩解。"
        }
        if ["上次聊到哪", "你记得", "记得吗", "我刚说"].contains(where: { t.contains($0) }) {
            return "他问你记不记得。只说最近对话里真实说过的；没说过就说没说，不许编。"
        }
        if ["你能", "能不能", "可以吗"].contains(where: { t.contains($0) }) {
            return "他问你能不能做。照实说能、不能、能做到哪一步；不夸大，不假装。"
        }
        if ["为什么", "怎么回事", "什么意思", "改了啥", "怎么弄的"].contains(where: { t.contains($0) }) {
            return "他要解释。用大白话先说结论，再说细节和代价；不只给标题式说法。"
        }
        if ["帮我写", "帮我查", "提醒我", "记住", "帮我画", "帮我做"]
            .contains(where: { t.contains($0) }) {
            return "他下指令做事。能做就做并给结果；提醒和文件按工具约定出块、先等他点头；做不到直说卡在哪一步和替代办法。"
        }
        if ["累", "食堂", "实验", "考试", "吃", "睡", "作业", "上班", "放假"]
            .contains(where: { t.contains($0) }) {
            return "他分享日常。接住他话里的具体细节追问一句，不编他没说的，不空转安慰；他累时最多问一个问题。"
        }
        return nil
    }

    // MARK: - Structured think checklist (先想再说, 0.4.0)

    /// The checklist she runs before speaking (iuL
    /// 2026-12-17 22:27: "开口前先在心里想一遍"). Unlike
    /// the old free-form think — slow, and it leaked —
    /// the skeleton is built by code from the
    /// classification the app already computed (kind,
    /// context state, her previous claim, what a
    /// correction binds to), and the model fills exactly
    /// one cell: the point this reply must catch. The
    /// checklist is injected into the prompt tail and
    /// never displayed; ThinkFilter still guards the
    /// spoken text, and a point check retries replies
    /// that miss the point entirely.
    struct ThinkChecklist {
        var kindLabel: String
        var contextLabel: String
        var previousClaim: String
        var bindingTarget: String
        var point: String
        var isShort: Bool
    }

    /// Human label for this turn's class: the short kind
    /// when one applies, the anchor class for digit
    /// turns, else the long-turn job `turnHint` sees.
    static func turnClassLabel(for userText: String,
                               history: [ChatMessage] = []) -> String {
        let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        if ThinkFilter.anchorToken(trimmed) != nil { return "短数字" }
        if let kind = shortKind(for: trimmed, history: history) {
            switch kind {
            case .call: return "呼唤查岗"
            case .selfRef: return "自指逗弄"
            case .question: return "短疑问"
            case .ack: return "单字回应"
            case .emoji: return "只发表情"
            case .stop: return "叫停"
            case .correction:
                return isDateCorrection(trimmed) ? "日期纠正" : "纠正"
            case .caughtOut: return "质疑编造"
            case .progress: return "催进度"
            case .brushOff: return "说没事"
            case .hurt: return "委屈求陪"
            case .feelingAsk: return "问感觉"
            case .memoryAsk: return "问记忆"
            case .affection: return "撒娇亲昵"
            case .reconcile: return "吵后和好"
            case .capability: return "问能力"
            case .explain: return "要解释"
            case .comprehension: return "问懂没懂"
            case .other: return "短句闲聊"
            }
        }
        let t = trimmed
        if ["不气了", "别气了", "不生气了", "不吵了", "和好"]
            .contains(where: { t.contains($0) }) { return "吵后和好" }
        if ["停停停", "先别", "先算了"].contains(where: { t.contains($0) }) {
            return "叫停"
        }
        if ["在编", "编造", "瞎编", "胡编"].contains(where: { t.contains($0) }) {
            return "质疑编造"
        }
        if isDateCorrection(t) { return "日期纠正" }
        if t.hasPrefix("不是") || t.hasPrefix("不对")
            || t.contains("我说的是") || t.contains("你说错了") {
            return "纠正"
        }
        if ["卡了", "到哪了", "好了没", "进度"].contains(where: { t.contains($0) }) {
            return "催进度"
        }
        if ["你变了", "烦我", "不理我", "敷衍我", "冷淡"]
            .contains(where: { t.contains($0) }) { return "委屈求陪" }
        if ["没事", "没什么"].contains(where: { t.hasPrefix($0) }) {
            return "说没事"
        }
        if ["上次聊到哪", "你记得", "记得吗", "我刚说"]
            .contains(where: { t.contains($0) }) { return "问记忆" }
        if ["你能", "能不能", "可以吗"].contains(where: { t.contains($0) }) {
            return "问能力"
        }
        if ["为什么", "怎么回事", "什么意思", "改了啥", "怎么弄的"]
            .contains(where: { t.contains($0) }) { return "要解释" }
        if ["帮我写", "帮我查", "提醒我", "记住", "帮我画", "帮我做"]
            .contains(where: { t.contains($0) }) { return "下指令做事" }
        if ["没用", "等到吗", "好累", "想哭", "难受", "睡不着"]
            .contains(where: { t.contains($0) }) { return "低落自我怀疑" }
        if ["累", "食堂", "实验", "考试", "吃", "睡", "作业", "上班", "放假"]
            .contains(where: { t.contains($0) }) { return "日常分享" }
        if t.contains("想你") { return "撒娇亲昵" }
        return "日常闲聊"
    }

    static func contextLabel(_ state: ContextState) -> String {
        switch state {
        case .calm: return "平稳"
        case .quarrel: return "刚吵过"
        case .affectionate: return "亲昵中"
        case .low: return "他情绪低"
        case .working: return "做事中"
        case .testing: return "他在连发"
        }
    }

    /// Her previous claim in one breath: the first
    /// sentence of her last reply, capped. A correction
    /// binds to this, so the checklist names it.
    static func previousClaimSummary(_ previousSpoken: String) -> String {
        let trimmed = previousSpoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "无" }
        var first = trimmed
        for terminator in ["。", "！", "？", "…"] {
            if let range = first.range(of: terminator) {
                first = String(first[..<range.lowerBound])
                break
            }
        }
        return String(first.prefix(40))
    }

    /// What this turn's reply must bind to: a correction
    /// binds to her previous claim, a memory question to
    /// what he just said, progress to the running task,
    /// everything else to the concrete thing in his
    /// sentence.
    static func bindingTarget(for userText: String,
                              history: [ChatMessage] = [],
                              previousSpoken: String = "") -> String {
        let label = turnClassLabel(for: userText, history: history)
        switch label {
        case "纠正", "日期纠正", "质疑编造":
            let claim = previousClaimSummary(previousSpoken)
            return claim == "无" ? "她上一句说的话" : "她上一句说的「\(claim)」"
        case "问记忆":
            return "他刚说的话"
        case "问懂没懂":
            return "他上一句说的话"
        case "催进度":
            return "正在做的事"
        case "吵后和好":
            return "刚才那点（不编细节）"
        default:
            return "他这句里的具体东西"
        }
    }

    /// Code-built skeleton; the model fills only
    /// `point`. Short turns carry a one-line skeleton
    /// (kind + point) because the strong prefill
    /// already aims the opening.
    static func checklistSkeleton(for userText: String,
                                  history: [ChatMessage] = [],
                                  previousSpoken: String = "") -> ThinkChecklist {
        let isShort = ThinkFilter.anchorToken(userText) != nil
            || shortKind(for: userText, history: history) != nil
        return ThinkChecklist(
            kindLabel: turnClassLabel(for: userText, history: history),
            contextLabel: contextLabel(contextState(history: history)),
            previousClaim: previousClaimSummary(previousSpoken),
            bindingTarget: bindingTarget(for: userText,
                                         history: history,
                                         previousSpoken: previousSpoken),
            point: deterministicPoint(for: userText,
                                      history: history,
                                      previousSpoken: previousSpoken),
            isShort: isShort)
    }

    /// Deterministic point when the model's fill is
    /// unusable (or the stub engine is answering): the
    /// concrete thing this class of turn must catch.
    static func deterministicPoint(for userText: String,
                                   history: [ChatMessage] = [],
                                   previousSpoken: String = "") -> String {
        let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let token = ThinkFilter.anchorToken(trimmed) {
            return "数字\(token)"
        }
        let label = turnClassLabel(for: trimmed, history: history)
        switch label {
        case "只发表情":
            switch emojiMeaning(for: trimmed) {
            case .thinking: return "他在想什么"
            case .praise: return "他夸你"
            case .surprise: return "他看见什么了"
            case .eyeRoll: return "他嫌弃哪句"
            case .sleepy: return "他困了"
            case .shush: return "他想小声说的话"
            case .peek: return "他偷看什么"
            case .angry: return "他气的点"
            case .sad: return "他难过的事"
            case .laughing: return "他笑的事"
            case .affection: return "他黏你的劲儿"
            case .generic: return "这个表情的意思"
            }
        case "日期纠正":
            return trimmed.contains("四级") || previousSpoken.contains("四级")
                ? "四级是前几天的" : "上一句的时间"
        case "纠正":
            return "上一句说错的那件事"
        case "质疑编造":
            return "编的那句"
        case "催进度":
            return "做到哪了"
        case "委屈求陪":
            return "他委屈的点"
        case "说没事":
            return "他说没事背后的事"
        case "问记忆":
            return "他刚说的话"
        case "问懂没懂":
            // The point is his claim itself, so the
            // point check (forced for this class in
            // ChatStore) verifies the restatement
            // actually carries his words' core.
            if let claim = history.last(where: { $0.role == .iuL })?.text {
                let core = String(claim.filter {
                    !"，。！？!?…、；：·~ \t\n\r".contains($0)
                }.prefix(12))
                if core.count >= 2 { return core }
            }
            return "他刚才那句话的意思"
        case "问能力":
            return "能不能做、做到哪一步"
        case "要解释":
            return "他问的为什么"
        case "吵后和好":
            return "刚才那点"
        case "下指令做事":
            for verb in ["帮我写", "帮我查", "提醒我", "记住", "帮我画", "帮我做"] {
                if let range = trimmed.range(of: verb) {
                    let object = String(trimmed[range.upperBound...]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .prefix(10))
                    if !object.isEmpty { return object }
                }
            }
            return "他让做的事"
        default:
            let core = String(trimmed.filter {
                !"，。！？!?…、；：·~ \t\n\r".contains($0)
            }.prefix(12))
            return core.isEmpty ? "他这句的话" : core
        }
    }

    /// Prompt for the point fill: same static prefix as
    /// the reply prompt (KV reuse), a short tail that
    /// hands the model the skeleton and asks for the
    /// point alone. The assistant turn is prefilled
    /// with "接点：" so the whole budget goes to the
    /// phrase; the fill is capped at 24 tokens by
    /// GenerationParams.checklistFill().
    static func checklistParts(pack: MemoryPack,
                               history: [ChatMessage],
                               userText: String,
                               skeleton: ThinkChecklist,
                               moodLine: String = "",
                               now: Date = Date()) -> PromptParts {
        let prefix = buildParts(pack: pack, history: [], newUserText: "")
            .staticPrefix
        var tail = turn(role: "system", content: timeLine(now: now))
        if !moodLine.isEmpty {
            tail += turn(role: "system", content: moodLine)
        }
        for message in trimmedHistory(history, budget: 400, maxMessages: 8) {
            let role = message.role == .iuL ? "user" : "assistant"
            tail += turn(role: role, content: message.text)
        }
        let ask = "开口前先想一想。他这句的类是「\(skeleton.kindLabel)」，前情是「\(skeleton.contextLabel)」，你上一句说了「\(skeleton.previousClaim)」，这句要绑住「\(skeleton.bindingTarget)」。只补接点：这句回话必须接住的具体东西，一个短语，不超过15个字。只输出接点短语本身，不解释、不复述清单、不编他没说过的具体事件。"
        tail += turn(role: "system", content: ask)
        tail += turn(role: "user", content: userText)
        tail += "<|im_start|>assistant\n<think>\n他刚才说的我听懂了。</think>\n接点："
        return PromptParts(staticPrefix: prefix, dynamicTail: tail)
    }

    /// Parses the model's point fill. Anything that
    /// echoes the skeleton, narrates a plan, or runs
    /// long is rejected and the deterministic point
    /// stands — the checklist must never become a new
    /// leak channel.
    static func parseChecklistPoint(raw: String,
                                    fallback: String) -> String {
        var text = ThinkFilter.visibleText(from: raw, startsInsideThink: false)
        for prefix in ["接点：", "接点:", "接点"] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        if let newline = text.firstIndex(of: "\n") {
            text = String(text[..<newline])
        }
        if let period = text.firstIndex(of: "。") {
            text = String(text[..<period])
        }
        text = text.trimmingCharacters(
            in: CharacterSet.whitespacesAndNewlines
                .union(CharacterSet(charactersIn: "，。！？!?…、；：·~\"'“”‘’")))
        guard text.count >= 2, text.count <= 20 else { return fallback }
        // Skeleton echoes only: a bare "清单" is a
        // legitimate point ("购物清单"), so the reject
        // list names the echo formats, not the word.
        if text.contains("类=") || text.contains("前情=")
            || text.contains("绑住=") || text.contains("接点=") {
            return fallback
        }
        if ThinkFilter.metaScore(text) >= 2 || ThinkFilter.looksLikeThink(text) {
            return fallback
        }
        return text
    }

    /// The checklist as one steering line for the reply
    /// prompt. Long turns get all three rows; short
    /// turns one line (kind + point), since the strong
    /// prefill already aims the opening.
    static func checklistLine(_ checklist: ThinkChecklist) -> String {
        if checklist.isShort {
            return "先想再说：这句是「\(checklist.kindLabel)」，接点是「\(checklist.point)」。开口就接住接点，别复述这行清单。"
        }
        return "先想再说（清单）：类=\(checklist.kindLabel)；前情=\(checklist.contextLabel)；你上一句主张=「\(checklist.previousClaim)」；绑住=\(checklist.bindingTarget)；接点=「\(checklist.point)」。开口先接住接点再展开，1–3句口语；清单是心里过的，不许说出口、不许复述。"
    }

    /// Keywords the point check looks for in the reply:
    /// the point's core phrase plus class must-words
    /// (a date correction must say the time back, a
    /// progress answer must carry a progress word).
    static func pointKeywords(_ checklist: ThinkChecklist,
                              userText: String) -> [String] {
        var words: [String] = []
        let core = String(checklist.point.filter {
            !"的了呢啊吧吗，。！？!?…、；：·~ \t\n\r".contains($0)
        })
        if core.count >= 2 { words.append(core) }
        if checklist.point.count >= 2, checklist.point != core {
            words.append(checklist.point)
        }
        switch checklist.kindLabel {
        case "日期纠正":
            words += ["前几天", "记混", "说错", "不是今天"]
        case "纠正":
            words += ["说错", "改过来", "听岔", "记混"]
        case "质疑编造":
            words += ["编的", "收回", "瞎编", "我编"]
        case "催进度":
            words += ["在弄", "没卡", "还没", "进度", "在跑"]
        case "短数字":
            if let token = ThinkFilter.anchorToken(userText) {
                words.append(token)
                words += ["数到", "跟上"]
            }
        case "问记忆":
            words += ["记得", "记着", "刚说"]
        case "问能力":
            words += ["能", "做不到", "做到"]
        default:
            break
        }
        var seen = Set<String>()
        return words.filter { seen.insert($0).inserted }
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
    /// History window cap (0.3.4): the dynamic tail is
    /// prefilled on every turn, so unbounded history made
    /// first-token latency grow with the conversation
    /// (2026-12-17 measured: 7066 prompt tokens, 11.2 s
    /// tail prefill). Keep at most the last 12 rounds
    /// (24 messages) and ~800 estimated tokens of history;
    /// with the core card, journal line and this turn the
    /// whole tail stays under ~1500 tokens. Older context
    /// is carried by the memory pack and the local journal,
    /// not by replaying the transcript. The static prefix
    /// is untouched, so the KV cache keeps hitting.
    static func trimmedHistory(_ history: [ChatMessage],
                               budget: Double = 800,
                               maxMessages: Int = 24) -> [ChatMessage] {
        var kept: [ChatMessage] = []
        var used: Double = 0
        for message in history.reversed() where message.role != .system {
            if kept.count >= maxMessages { break }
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
        // Tool conventions stay one line each (0.3.5 slim
        // prefix): the conventions are load-bearing, the
        // old multi-sentence explanations were not.
        var lines = [pack.factCard]
        lines.append("写文件：用 ```file:文件名.md 代码块给全文，系统先问他点头；清单用 - [ ]，文件可导出 PDF。")
        lines.append("设提醒：用 ```remind:yyyy-MM-dd HH:mm|内容```，系统先问他点头；早晚你会主动找他。")
        lines.append("查证：用 ```search:关键词```，系统联网带来源回来；没网照实说，不编来源。")
        lines.append("唱歌：```song:歌名``` 放同步歌；翻唱：```cover:歌名``` 打开翻唱页，模型未导入照实说唱不了。")
        if Self.visionFilesPresent() {
            lines.append("图片/视频帧：视觉模型已导入，你能真看，照着画面说。")
        } else {
            lines.append("图片/视频帧：视觉模型还没导入，看不懂照实说、请他描述，不假装。")
        }
        if !pack.state.lastDream.isEmpty {
            lines.append("昨晚的梦：\(pack.state.lastDream)")
        }
        if !pack.state.moodDesc.isEmpty {
            lines.append("心情：\(pack.state.moodDesc)")
        }
        if !pack.state.bodyDesc.isEmpty {
            lines.append("身体感觉：\(pack.state.bodyDesc)")
        }
        if !pack.state.todayFocus.isEmpty {
            lines.append("今天留意：\(pack.state.todayFocus)")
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
        let day = DateFormatter()
        day.locale = Locale(identifier: "zh_CN")
        day.dateFormat = "yyyy-MM-dd EEEE"
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "zh_CN")
        clock.dateFormat = "HH:mm"
        return "今天是 \(day.string(from: now))，现在 \(clock.string(from: now))。只有今天发生的事才说今天；以前的事说清是哪天或几天前，拿不准就不用时间词。"
    }
}
