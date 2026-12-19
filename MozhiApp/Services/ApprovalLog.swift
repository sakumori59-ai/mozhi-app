import Foundation

/// One decided approval, shown in the status page's
/// 批准记录 (iuL 录屏 sy-05: 标题 + 说明 +
/// 「已允许这项任务 · 1小时前」).
struct ApprovalRecord: Identifiable, Codable {
    let id: UUID
    var title: String
    var detail: String
    var result: String
    var date: Date
}

/// The phone's own approval history: every time
/// iuL taps 写入/不要/设上 on a pending write or
/// reminder, the decision lands here so the 批准
/// tab can show 批准记录 like Muse does. Only
/// decisions made on this phone are recorded —
/// cloud-side approvals stay in the cloud log.
@MainActor
final class ApprovalLog: ObservableObject {
    static let shared = ApprovalLog()

    @Published private(set) var records: [ApprovalRecord] = []

    private static let key = "mozhi.approvalLog.v1"
    private static let cap = 60

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode(
               [ApprovalRecord].self, from: data) {
            records = decoded
        }
    }

    func record(title: String, detail: String, result: String) {
        let entry = ApprovalRecord(id: UUID(), title: title,
                                   detail: detail, result: result,
                                   date: Date())
        records.insert(entry, at: 0)
        if records.count > Self.cap {
            records = Array(records.prefix(Self.cap))
        }
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
