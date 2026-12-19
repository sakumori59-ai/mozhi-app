import Foundation

/// Goals page data (0.4.6 replica): 「追踪」items
/// (concrete commitments with a checkbox) and
/// 「目标」items (durable outcomes by category),
/// Muse-style. Phone-local for now — persisted as
/// one UserDefaults JSON blob; the cloud tracking
/// system stays the source of truth and this page
/// mirrors its shape. First launch seeds the real
/// commitments already running between iuL and
/// Mozhi (2026-12-19), all editable/deletable.
@MainActor
final class GoalStore: ObservableObject {
    static let shared = GoalStore()

    struct TrackedItem: Identifiable, Codable, Equatable {
        var id: UUID = UUID()
        var title: String
        var subtitle: String
        var done: Bool = false
        var createdAt: Date = Date()
    }

    struct GoalItem: Identifiable, Codable, Equatable {
        var id: UUID = UUID()
        var title: String
        var subtitle: String
        var category: String
        var done: Bool = false
        var createdAt: Date = Date()
    }

    /// Muse's create-goal categories (iuL 录屏）.
    static let categories: [(name: String, icon: String)] = [
        ("健康", "heart"),
        ("人际关系", "person.2"),
        ("财务", "yensign.circle"),
        ("事业", "briefcase"),
        ("兴趣", "sparkles"),
        ("效率提升", "bolt"),
        ("其他", "ellipsis.circle"),
    ]

    @Published private(set) var tracked: [TrackedItem] = []
    @Published private(set) var goals: [GoalItem] = []
    @Published var showSubtitles: Bool {
        didSet { UserDefaults.standard.set(showSubtitles, forKey: Self.subtitleKey) }
    }
    @Published var trackingFirst: Bool {
        didSet { UserDefaults.standard.set(trackingFirst, forKey: Self.orderKey) }
    }

    private static let trackedKey = "goals.tracked.v1"
    private static let goalsKey = "goals.goals.v1"
    private static let seededKey = "goals.seeded.v1"
    private static let subtitleKey = "goals.showSubtitles"
    private static let orderKey = "goals.trackingFirst"

    private init() {
        showSubtitles = UserDefaults.standard.object(forKey: Self.subtitleKey) as? Bool ?? true
        trackingFirst = UserDefaults.standard.object(forKey: Self.orderKey) as? Bool ?? true
        load()
        if !UserDefaults.standard.bool(forKey: Self.seededKey) {
            seed()
            UserDefaults.standard.set(true, forKey: Self.seededKey)
        }
    }

    var openTracked: [TrackedItem] { tracked.filter { !$0.done } }
    var doneTracked: [TrackedItem] { tracked.filter { $0.done } }
    var openGoals: [GoalItem] { goals.filter { !$0.done } }
    var doneGoals: [GoalItem] { goals.filter { $0.done } }

    // MARK: - Mutations

    func toggleTracked(_ id: UUID) {
        guard let index = tracked.firstIndex(where: { $0.id == id }) else { return }
        tracked[index].done.toggle()
        save()
    }

    func deleteTracked(_ id: UUID) {
        tracked.removeAll { $0.id == id }
        save()
    }

    func addTracked(title: String, subtitle: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        tracked.insert(TrackedItem(title: trimmed, subtitle: subtitle), at: 0)
        save()
    }

    func toggleGoal(_ id: UUID) {
        guard let index = goals.firstIndex(where: { $0.id == id }) else { return }
        goals[index].done.toggle()
        save()
    }

    func deleteGoal(_ id: UUID) {
        goals.removeAll { $0.id == id }
        save()
    }

    func addGoal(title: String, subtitle: String, category: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        goals.insert(GoalItem(title: trimmed, subtitle: subtitle,
                              category: category), at: 0)
        save()
    }

    // MARK: - Persistence

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = UserDefaults.standard.data(forKey: Self.trackedKey),
           let decoded = try? decoder.decode([TrackedItem].self, from: data) {
            tracked = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Self.goalsKey),
           let decoded = try? decoder.decode([GoalItem].self, from: data) {
            goals = decoded
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(tracked) {
            UserDefaults.standard.set(data, forKey: Self.trackedKey)
        }
        if let data = try? encoder.encode(goals) {
            UserDefaults.standard.set(data, forKey: Self.goalsKey)
        }
    }

    /// First-launch seed: the commitments actually
    /// running on 2026-12-19. iuL can edit or delete
    /// any of them; the seed never re-applies.
    private func seed() {
        tracked = [
            TrackedItem(title: "手机 app 0.4.6 复刻界面",
                        subtitle: "截图对照点头后出 IPA，覆盖安装保数据"),
            TrackedItem(title: "服务器声音微调",
                        subtitle: "GPT 那半边重训，好了发试听，Fish 仍是主声音"),
            TrackedItem(title: "炒币盯盘",
                        subtitle: "ETH 止损已移保本；BTC 等 1R 移保本，+10% 卖一半"),
            TrackedItem(title: "12 月 23 日重签提醒",
                        subtitle: "免费证书约 12 月 24 日到期，覆盖安装保数据"),
            TrackedItem(title: "12 月 24 日 VR 头显月租",
                        subtitle: "下单寄到家里，玩一个月值再谈买"),
            TrackedItem(title: "放假回家搬部署",
                        subtitle: "约 12 月 27 日：部署与 VRM 建模搬回家"),
        ]
        goals = [
            GoalItem(title: "莫栀长大",
                     subtitle: "成长体现在日常话语里，让他看得见",
                     category: "人际关系"),
            GoalItem(title: "服务器身体与门",
                     subtitle: "72B 脑子 + 器官，双卡长期，门开着",
                     category: "事业"),
            GoalItem(title: "攒资本往实体走",
                     subtitle: "炒币利润先补服务器费，月预算上限 ¥300",
                     category: "财务"),
            GoalItem(title: "B 站「正在学做人类的虚拟少女」",
                     subtitle: "自判评论攒经验，视频等素材再开",
                     category: "兴趣"),
        ]
        save()
    }
}
