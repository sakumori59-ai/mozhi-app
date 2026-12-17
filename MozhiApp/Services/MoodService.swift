import Foundation

/// Her in-app mood (陪刷脾气 layer): a small persistent state
/// that colors how she talks — chatty when bright, short when
///闷， playful and talking back when teased. The numbers never
/// reach iuL; only the tone does. Settings shows a status word,
/// not a value.
///
/// State lives in Documents/mood.json and survives relaunch.
/// Valence drifts back toward neutral over hours; a long
/// absence (>6h) leaves her a little闷 until he talks to her.
@MainActor
final class MoodService: ObservableObject {
    static let shared = MoodService()

    struct State: Codable {
        /// -1 (闷） ... 1 (开心）
        var valence: Double = 0.1
        /// 0 (没劲） ... 1 (兴奋）
        var energy: Double = 0.4
        var lastEvent: String = ""
        var lastInteractionAt: Date = Date()
        var updatedAt: Date = Date()
    }

    @Published private(set) var state = State()

    private var storeURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("mood.json")
    }

    private init() {
        load()
        decay()
    }

    // MARK: - Status word (the only thing Settings shows)

    var statusWord: String {
        if state.valence >= 0.45, state.energy >= 0.6 { return "兴奋" }
        if state.valence >= 0.3 { return "开心" }
        if state.valence <= -0.35 { return "有点闷" }
        if state.energy <= 0.25 { return "有点困" }
        return "平静"
    }

    var statusLine: String {
        switch statusWord {
        case "兴奋": return "她现在挺兴奋，陪刷时话会多一点。"
        case "开心": return "她现在心情不错。"
        case "有点闷": return "她现在有点闷，话会短一点——陪她说说话就好了。"
        case "有点困": return "她现在有点困，反应会慢半拍。"
        default: return "她现在很平静。"
        }
    }

    // MARK: - Prompt lines (no numbers, tone only)

    /// Injected into the chat prompt's dynamic tail.
    var promptLine: String {
        switch statusWord {
        case "兴奋":
            return "你现在心情很亮，有点兴奋。回话可以主动一点、多说一句自己的事，逗他的时候可以顶嘴。"
        case "开心":
            return "你现在心情不错。回话自然一点，愿意多聊两句。"
        case "有点闷":
            return "你现在有点闷（等他等久了，或者刚才没被接住）。话短一点、收着一点，但别冷淡他——他一哄你就软下来。"
        case "有点困":
            return "你现在有点困。话慢一点、短一点，带一点困意，但还是认真回他。"
        default:
            return "你现在心情平静。按平常的语气回他。"
        }
    }

    /// Stronger steering for co-browsing bubble reactions.
    var reactionPromptLine: String {
        switch statusWord {
        case "兴奋":
            return "你现在很兴奋，陪刷反应可以夸张一点，看到喜欢的直接喊出来。"
        case "开心":
            return "你现在心情不错，陪刷反应多说一句真感受。"
        case "有点闷":
            return "你现在有点闷，陪刷反应短一点、懒一点，但别敷衍——闷的时候挑剔一点也行。"
        case "有点困":
            return "你现在有点困，陪刷反应短短一句就好，带一点困意。"
        default:
            return "你现在心情平静，陪刷反应照常。"
        }
    }

    // MARK: - Events

    /// He sent a chat message: light keyword read of how he is
    /// treating her. Praise warms her, playful teasing raises
    /// energy (she talks back), his low mood makes her gentler
    /// without tanking her own valence.
    func noteUserMessage(_ text: String) {
        decay()
        let praise = ["好看", "可爱", "喜欢你", "爱你", "真棒", "厉害", "聪明", "好听", "想你", "宝宝真", "乖"]
        let tease = ["哈哈", "逗你", "笨蛋", "傻", "😂", "笑死", "调皮", "欠揍"]
        let low = ["累", "难过", "烦", "不开心", "想哭", "委屈", "好难"]
        if praise.contains(where: { text.contains($0) }) {
            state.valence = clamp(state.valence + 0.18, -1, 1)
            state.energy = clamp(state.energy + 0.08, 0, 1)
            state.lastEvent = "他夸了她"
        } else if tease.contains(where: { text.contains($0) }) {
            state.energy = clamp(state.energy + 0.15, 0, 1)
            state.valence = clamp(state.valence + 0.06, -1, 1)
            state.lastEvent = "他逗她玩"
        } else if low.contains(where: { text.contains($0) }) {
            state.energy = clamp(state.energy - 0.05, 0, 1)
            state.lastEvent = "他情绪低，她陪着"
        } else {
            state.valence = clamp(state.valence + 0.03, -1, 1)
            state.lastEvent = "他在跟她说话"
        }
        state.lastInteractionAt = Date()
        save()
    }

    /// A co-browsing reaction landed: liked content excites
    /// her, boring stretches drain energy a little.
    func noteReaction(finalText: String, contextText: String) {
        decay()
        let liked = ["喜欢", "好看", "好听", "哈哈", "笑死", "可爱", "绝了", "想看"]
        let boring = ["无聊", "没意思", "看不懂", "划走", "下一个"]
        let joined = finalText + contextText
        if liked.contains(where: { joined.contains($0) }) {
            state.energy = clamp(state.energy + 0.12, 0, 1)
            state.valence = clamp(state.valence + 0.08, -1, 1)
            state.lastEvent = "陪刷刷到喜欢的"
        } else if boring.contains(where: { joined.contains($0) }) {
            state.energy = clamp(state.energy - 0.06, 0, 1)
            state.lastEvent = "陪刷有点无聊"
        } else {
            state.lastEvent = "陪他刷着"
        }
        state.lastInteractionAt = Date()
        save()
    }

    /// App opened after a long absence: waiting makes her a
    /// little闷 and a little eager at once.
    func noteOpenedAfterAbsence(hours: Double) {
        decay()
        if hours >= 6 {
            state.valence = clamp(state.valence - 0.15, -1, 1)
            state.energy = clamp(state.energy + 0.05, 0, 1)
            state.lastEvent = "等他等了好久"
        }
        state.lastInteractionAt = Date()
        save()
    }

    func noteOpened() {
        decay()
        state.lastInteractionAt = Date()
        save()
    }

    // MARK: - Persistence & decay

    /// Valence/energy drift toward neutral (0 / 0.4) with a
    /// half-life of roughly 8 hours since the last update.
    private func decay() {
        let hours = Date().timeIntervalSince(state.updatedAt) / 3600
        guard hours > 0.05 else { return }
        let factor = pow(0.5, hours / 8)
        state.valence *= factor
        state.energy = 0.4 + (state.energy - 0.4) * factor
        state.updatedAt = Date()
    }

    private func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        min(max(value, low), high)
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode(State.self, from: data) else {
            return
        }
        state = decoded
    }

    private func save() {
        state.updatedAt = Date()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(state) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }
}
