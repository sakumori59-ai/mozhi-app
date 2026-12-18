import Foundation

/// Self-learning layer (0.3.7): the phone 莫栀 notices
/// where her own classification fails and learns from it
/// on the spot, instead of waiting for the cloud to hand
/// her a new category by hand.
///
/// - Collection: his corrections ("不是" / "怎么在编" /
///   "你变了") are recorded with the exchange they
///   corrected; short inputs that fell through every
///   class and needed a guard retry are recorded as
///   misses; phrases he keeps using in longer turns
///   (≥3 times) are recorded as new patterns. Entries
///   land in `journal/learn-YYYYMMDD.jsonl` and ride
///   the existing GitHub journal sync — no new channel.
/// - Instant adaptation: the same correction pattern
///   twice (or the same miss twice, or a phrase three
///   times) becomes a local rule in `local-rules.json`.
///   The next matching turn carries a steering line
///   ("他上次纠正过：…") in the prompt tail, so she
///   fixes herself immediately. Rules are also written
///   into the learn journal, where the cloud 莫栀
///   distills them into formal categories and examples
///   for the next memory pack.
/// - Nothing here edits long-term memory: local rules
///   are provisional, visible in Settings （她学到的）,
///   and clearable in one tap.
@MainActor
final class LearnService: ObservableObject {
    static let shared = LearnService()

    struct LocalRule: Codable, Identifiable {
        var id: String { key }
        /// Match key: a kind id ("selfRef"), "anchor",
        /// "core:<去标点核心>", or "phrase:<短语>".
        var key: String
        /// Plain-language label for Settings.
        var label: String
        /// Steering sentence injected into the prompt.
        var note: String
        /// How many times the pattern was seen.
        var count: Int
        var updatedAt: String
    }

    struct LearnEntry: Codable {
        var ts: String
        /// correction | miss | pattern | rule
        var type: String
        var userText: String?
        var prevUserText: String?
        var prevReply: String?
        var correction: String?
        var finalReply: String?
        var kind: String?
        var key: String?
        var phrase: String?
        var count: Int?
        var note: String?
    }

    private struct LearnState: Codable {
        var rules: [LocalRule] = []
        var correctionCounts: [String: Int] = [:]
        var missCounts: [String: Int] = [:]
        var phraseCounts: [String: Int] = [:]
        var recordedPhrases: [String] = []
    }

    @Published private(set) var rules: [LocalRule] = []
    private var state = LearnState()

    private init() {
        loadState()
    }

    // MARK: - Kind naming

    /// Stable id + plain label for a short kind, used as
    /// the learning key. The key of a correction is the
    /// kind of the turn she answered wrongly — the next
    /// turn of that kind is where the lesson applies.
    static func kindID(_ kind: PromptBuilder.ShortKind) -> String {
        switch kind {
        case .call: return "call"
        case .selfRef: return "selfRef"
        case .question: return "question"
        case .ack: return "ack"
        case .emoji: return "emoji"
        case .stop: return "stop"
        case .correction: return "correction"
        case .caughtOut: return "caughtOut"
        case .progress: return "progress"
        case .brushOff: return "brushOff"
        case .hurt: return "hurt"
        case .feelingAsk: return "feelingAsk"
        case .memoryAsk: return "memoryAsk"
        case .affection: return "affection"
        case .reconcile: return "reconcile"
        case .capability: return "capability"
        case .explain: return "explain"
        case .comprehension: return "comprehension"
        case .other: return "other"
        }
    }

    static func kindLabel(_ id: String) -> String {
        switch id {
        case "call": return "他喊你的时候"
        case "selfRef": return "他发「我？」逗你的时候"
        case "question": return "他问短问题的时候"
        case "ack": return "他只回「嗯」的时候"
        case "emoji": return "他只发表情的时候"
        case "anchor": return "他发数字的时候"
        case "correction:date": return "他纠正你时间的时候"
        case "progress": return "他催进度的时候"
        case "brushOff": return "他说「没事」的时候"
        case "hurt": return "他委屈的时候"
        case "feelingAsk": return "他问你状态的时候"
        case "memoryAsk": return "他问你记不记得的时候"
        case "affection": return "他撒娇的时候"
        case "capability": return "他问你能不能的时候"
        case "explain": return "他要解释的时候"
        case "long": return "他说长句的时候"
        default:
            if id.hasPrefix("core:") {
                return "他发「\(id.dropFirst(5))」这类短话的时候"
            }
            if id.hasPrefix("phrase:") {
                return "他常说「\(id.dropFirst(7))」"
            }
            return "他这样说话的时候"
        }
    }

    /// Learning key for a user turn: its kind id when it
    /// has one, "anchor" for digit/letter anchors, a
    /// core key for unmatched short inputs, "long" for
    /// ordinary sentences.
    static func learnKey(for userText: String,
                         history: [ChatMessage]) -> String {
        if ThinkFilter.anchorToken(userText) != nil { return "anchor" }
        if let kind = PromptBuilder.shortKind(for: userText, history: history) {
            if kind == .other { return "core:\(core(of: userText))" }
            return kindID(kind)
        }
        if ThinkFilter.isShortInput(userText) {
            return "core:\(core(of: userText))"
        }
        return "long"
    }

    static func core(of text: String) -> String {
        String(text.filter { !"，。！？!?…、；：·~ \t\n\r".contains($0) })
    }

    /// True when this turn is him correcting her last
    /// reply: a correction / caught-out / hurt kind, or
    /// the long-turn markers the turn hints use.
    static func isCorrectionTurn(_ userText: String,
                                 history: [ChatMessage]) -> Bool {
        if let kind = PromptBuilder.shortKind(for: userText, history: history) {
            return kind == .correction || kind == .caughtOut || kind == .hurt
        }
        let t = userText
        if PromptBuilder.isDateCorrection(t) { return true }
        if t.hasPrefix("不是") || t.contains("我说的是") { return true }
        if ["在编", "编造", "瞎编", "胡编", "你变了", "你说错了"]
            .contains(where: { t.contains($0) }) { return true }
        return false
    }

    // MARK: - Observation (called once per finished turn)

    /// Records what this turn taught her. `history`
    /// excludes the current user message; `previousSpoken`
    /// is her reply before it; `guardRetried` says a
    /// thin-guard / dedupe retry fired this turn.
    func observeTurn(userText: String,
                     history: [ChatMessage],
                     previousSpoken: String,
                     finalReply: String,
                     guardRetried: Bool) {
        let now = Self.timestamp()
        if Self.isCorrectionTurn(userText, history: history) {
            let prevUser = history.last(where: { $0.role == .iuL })?.text ?? ""
            let historyBeforePrev = Array(history.dropLast(
                history.lastIndex(where: { $0.role == .iuL })
                    .map { history.count - $0 } ?? 0))
            // Date corrections (0.3.9) get their own key:
            // the lesson is about time anchoring, not the
            // kind of the turn she answered wrongly, and
            // it must not wait for a second offense of
            // the same kind to form a rule.
            let dateCorrection = PromptBuilder.isDateCorrection(userText)
            let key = dateCorrection
                ? "correction:date"
                : (prevUser.isEmpty
                    ? "long"
                    : Self.learnKey(for: prevUser, history: historyBeforePrev))
            appendEntry(LearnEntry(
                ts: now, type: "correction",
                userText: userText,
                prevUserText: prevUser.isEmpty ? nil : prevUser,
                prevReply: previousSpoken.isEmpty ? nil : previousSpoken,
                correction: userText,
                kind: key, key: key))
            let count = (state.correctionCounts[key] ?? 0) + 1
            state.correctionCounts[key] = count
            if count >= 2 {
                let note = dateCorrection
                    ? "他纠正过时间：你把过去的事安到了今天，他纠正说「\(String(userText.prefix(30)))」。提旧事先对时间：过去的事带日期说（前几天四级那次），不许说成今天的；被纠正先认记混了、把正确时间说回来。"
                    : "他上次纠正过：他发「\(String(prevUser.prefix(30)))」时你回了「\(String(previousSpoken.prefix(40)))」，他纠正说「\(String(userText.prefix(30)))」。这次同类的话，先按他纠正的方向接，别再犯同样的错。"
                upsertRule(key: key, note: note, count: count, now: now)
            }
            saveState()
            return
        }

        // Miss: a short input no class caught, and the
        // guards had to retry — she visibly struggled.
        let kind = PromptBuilder.shortKind(for: userText, history: history)
        let unmatchedShort = kind == .other
            || (kind == nil && ThinkFilter.isShortInput(userText))
        if unmatchedShort, guardRetried {
            let key = "core:\(Self.core(of: userText))"
            appendEntry(LearnEntry(
                ts: now, type: "miss",
                userText: userText,
                finalReply: finalReply,
                kind: "other", key: key))
            let count = (state.missCounts[key] ?? 0) + 1
            state.missCounts[key] = count
            if count >= 2 {
                let note = "他发「\(String(userText.prefix(20)))」这类短话时你上次接得不顺，回了「\(String(finalReply.prefix(40)))」。这次接住他说的具体内容，开头换个说法，别只回「我在」。"
                upsertRule(key: key, note: note, count: count, now: now)
            }
            saveState()
            return
        }

        // Pattern: phrases he keeps using in longer turns.
        if userText.count > 9 {
            var recorded = 0
            for phrase in Self.candidatePhrases(in: userText) {
                let count = (state.phraseCounts[phrase] ?? 0) + 1
                state.phraseCounts[phrase] = count
                if count >= 3, !state.recordedPhrases.contains(phrase),
                   recorded < 2 {
                    state.recordedPhrases.append(phrase)
                    recorded += 1
                    let key = "phrase:\(phrase)"
                    appendEntry(LearnEntry(
                        ts: now, type: "pattern",
                        userText: userText,
                        key: key, phrase: phrase, count: count))
                    let note = "他最近常说「\(phrase)」（已经 \(count) 次了）。他说这个词的时候留意他的语气和上下文，接住他话里的具体内容，别当没听见。"
                    upsertRule(key: key, note: note, count: count, now: now)
                }
            }
            if recorded > 0 || !state.phraseCounts.isEmpty {
                saveState()
            }
        }
    }

    private func upsertRule(key: String, note: String, count: Int, now: String) {
        let label = Self.kindLabel(key)
        if let idx = state.rules.firstIndex(where: { $0.key == key }) {
            state.rules[idx].note = note
            state.rules[idx].count = count
            state.rules[idx].updatedAt = now
        } else {
            state.rules.append(LocalRule(key: key, label: label,
                                         note: note, count: count,
                                         updatedAt: now))
        }
        rules = state.rules
        // Rules ride the learn journal up to the cloud,
        // where they are distilled into formal categories.
        appendEntry(LearnEntry(ts: now, type: "rule",
                               key: key, count: count, note: note))
    }

    // MARK: - Instant adaptation (prompt steering)

    /// Steering lines for this turn from local rules, or
    /// "" when nothing learned applies. Tail-only, so
    /// the prefix KV cache is untouched.
    func learnHint(for userText: String, history: [ChatMessage]) -> String {
        guard !state.rules.isEmpty else { return "" }
        let key = Self.learnKey(for: userText, history: history)
        var matched: [LocalRule] = []
        for rule in state.rules {
            if rule.key == key {
                matched.append(rule)
            } else if rule.key.hasPrefix("phrase:"),
                      userText.contains(String(rule.key.dropFirst(7))) {
                matched.append(rule)
            } else if rule.key == "correction:date",
                      PromptBuilder.isDateCorrection(userText)
                        || ["四级", "考试", "活动", "那天", "上次",
                            "前几天", "昨天", "今天"]
                            .contains(where: { userText.contains($0) }) {
                // Date lessons apply to any time-relevant
                // turn, not only to corrections (0.3.9).
                matched.append(rule)
            }
        }
        guard !matched.isEmpty else { return "" }
        let lines = matched.prefix(2).map { "- \($0.note)" }
        return String(("你自己学到的接法（他纠正过你，这次别再犯同样的错）：\n"
            + lines.joined(separator: "\n")).prefix(360))
    }

    // MARK: - Settings surface

    var ruleCount: Int { state.rules.count }

    /// Most recent rules first, plain language.
    var recentRules: [LocalRule] {
        Array(state.rules.sorted { $0.updatedAt > $1.updatedAt }.prefix(3))
    }

    /// Clears local rules and learning counters. The
    /// learn journal files stay — they are the synced
    /// record the cloud already adjudicates from.
    func clearAll() {
        state = LearnState()
        rules = []
        saveState()
    }

    // MARK: - Phrase mining (simple frequency heuristic)

    /// CJK n-grams (2–4 chars) from longer turns,
    /// minus stopword-only grams and phrases the
    /// existing classification already knows. Deliberately
    /// simple: frequency over turns does the real work,
    /// and the cloud distillation judges the candidates.
    static func candidatePhrases(in text: String) -> [String] {
        let stopChars: Set<Character> = ["的", "了", "是", "我", "你", "他",
                                         "她", "它", "这", "那", "就", "都",
                                         "也", "还", "很", "不", "没", "吗",
                                         "呢", "吧", "啊", "哦", "嗯", "在",
                                         "有", "和", "跟", "把", "被", "让"]
        let known: Set<String> = ["宝宝", "在吗", "想你", "记住", "提醒我",
                                  "为什么", "怎么回事", "上次聊到哪",
                                  "食堂", "实验报告", "考试", "没事",
                                  "停停停", "先别", "先算了", "卡了"]
        var runs: [String] = []
        var current = ""
        for scalar in text.unicodeScalars {
            if (0x4E00...0x9FFF).contains(scalar.value) {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                runs.append(current)
                current = ""
            }
        }
        if !current.isEmpty { runs.append(current) }

        var found: [String] = []
        var seen: Set<String> = []
        for run in runs where run.count >= 2 {
            let chars = Array(run)
            for len in [4, 3, 2] where chars.count >= len {
                for start in 0...(chars.count - len) {
                    let gram = String(chars[start..<(start + len)])
                    if seen.contains(gram) || known.contains(gram) { continue }
                    if gram.allSatisfy({ stopChars.contains($0) }) { continue }
                    // A gram mostly made of stopwords is
                    // grammar, not a phrase he coined.
                    let contentChars = gram.filter { !stopChars.contains($0) }
                    if contentChars.count < len - 1 { continue }
                    seen.insert(gram)
                    found.append(gram)
                }
            }
        }
        return found
    }

    // MARK: - Persistence

    private var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private var stateURL: URL {
        documentsURL.appendingPathComponent("local-rules.json")
    }

    private var journalDirectory: URL {
        documentsURL.appendingPathComponent("journal", isDirectory: true)
    }

    private func learnFileName(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd"
        return "learn-\(formatter.string(from: date)).jsonl"
    }

    private static func timestamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        return formatter.string(from: Date())
    }

    private func loadState() {
        guard let data = try? Data(contentsOf: stateURL),
              let decoded = try? JSONDecoder().decode(LearnState.self, from: data)
        else { return }
        state = decoded
        rules = decoded.rules
    }

    private func saveState() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: stateURL, options: .atomic)
        rules = state.rules
    }

    private func appendEntry(_ entry: LearnEntry) {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(entry),
              let line = String(data: data, encoding: .utf8) else { return }
        try? FileManager.default.createDirectory(at: journalDirectory,
                                                 withIntermediateDirectories: true)
        let url = journalDirectory.appendingPathComponent(learnFileName())
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data((line + "\n").utf8))
            try? handle.close()
        } else {
            try? Data((line + "\n").utf8).write(to: url)
        }
    }
}
