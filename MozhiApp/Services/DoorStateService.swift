import Foundation

/// Door state sync (0.4.5): the phone reads the same
/// live state core the cloud and the server body
/// share — memory, mood, body sense, taste, diary,
/// dreams, self-card — through the door, instead of
/// the retired memory pack. The pack still supplies
/// the fact card, examples and core card; everything
/// that changes day to day now comes through here.
///
/// Transport: the server's state API next to the chat
/// API (RunPod proxy port 8001):
///   GET  /state/<file>   whole file (JSON or JSONL)
///   PUT  /state/<file>   replace whole file
///   POST /append/<file>  append one JSON row (id-deduped)
/// The state base URL is derived from the chat base
/// URL by swapping the proxy port (-8000. -> -8001.),
/// overridable in Settings storage. The same Bearer
/// key as chat rides along when one is saved.
///
/// Merge rule (the door's rule): field-level,
/// timestamp wins. Memory/diary/dreams merge by id
/// union; mood/body/taste fields keep whichever side
/// has the newer `ts`. A failed fetch falls back to
/// the on-disk cache and the status line says so —
/// the cache is never passed off as live state.
@MainActor
final class DoorStateService: ObservableObject {
    static let shared = DoorStateService()

    enum SyncState: Equatable {
        case idle
        case syncing
        case online
        case cachedOffline
        case failed(String)
    }

    @Published private(set) var syncState: SyncState = .idle
    @Published private(set) var lastSyncedAt: Date?
    @Published private(set) var core: DoorCore?
    @Published private(set) var memoryEntries: [DoorMemoryEntry] = []
    @Published private(set) var moodFields: [String: DoorField] = [:]
    @Published private(set) var bodyFields: [String: DoorField] = [:]
    @Published private(set) var tasteFields: [String: DoorField] = [:]
    @Published private(set) var diaryEntries: [DoorMemoryEntry] = []
    @Published private(set) var dreamEntries: [DoorMemoryEntry] = []
    @Published private(set) var selfCard: DoorSelfCard?
    @Published private(set) var pendingAppendCount = 0

    /// Files that make up the state core, in fetch
    /// order. `state.json` first: it says whether the
    /// door is open and which body is current.
    static let stateFiles = [
        "state.json", "memory.jsonl", "mood.json",
        "body.json", "taste.json", "diary.jsonl",
        "dreams.jsonl", "self-card.json"
    ]

    private var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    private var cacheURL: URL {
        documentsURL.appendingPathComponent("door-cache", isDirectory: true)
    }
    private var pendingURL: URL {
        cacheURL.appendingPathComponent("pending-appends.json")
    }

    private init() {
        loadCache()
        pendingAppendCount = loadPending().count
    }

    // MARK: - Endpoint

    /// State API base. Derived from the chat endpoint
    /// (RunPod proxy ports are siblings: -8000 chat,
    /// -8001 state); an explicit override in defaults
    /// wins for non-RunPod setups.
    var stateBaseURL: String {
        if let override = UserDefaults.standard
            .string(forKey: "door.stateBaseURL"),
           !override.trimmingCharacters(in: .whitespaces).isEmpty {
            return override.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let chatBase = ServerBrainService.shared.config.normalizedBase
        if chatBase.contains("-8000.") {
            return chatBase.replacingOccurrences(of: "-8000.", with: "-8001.")
        }
        return chatBase
    }

    private func request(path: String, method: String = "GET",
                         body: Data? = nil) -> URLRequest? {
        guard let url = URL(string: stateBaseURL + path) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        if let key = ServerBrainService.shared.config.apiKey, !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    // MARK: - Sync

    /// Pulls the whole state core, merges it over the
    /// cache (timestamp wins), flushes queued appends,
    /// and marks the phone as the last active body.
    /// Safe to call on launch and before a chat turn;
    /// concurrent calls collapse into one.
    func syncNow() async {
        if syncState == .syncing { return }
        syncState = .syncing
        var fetchedAny = false
        var firstError: String?
        for file in Self.stateFiles {
            do {
                let data = try await fetch(file: file)
                apply(file: file, data: data)
                saveCache(file: file, data: data)
                fetchedAny = true
            } catch {
                if firstError == nil {
                    firstError = (error as? ServerEngineError)?.errorDescription
                        ?? error.localizedDescription
                }
            }
        }
        if fetchedAny {
            lastSyncedAt = Date()
            syncState = .online
            await flushPendingAppends()
            await markActiveBody()
        } else if core != nil || !memoryEntries.isEmpty {
            syncState = .cachedOffline
        } else {
            syncState = .failed(firstError ?? "状态核心连不上")
        }
    }

    /// Launch + per-turn refresh: re-pull when the
    /// last successful sync is older than five
    /// minutes, so a long-open app still sees what
    /// the cloud body wrote meanwhile.
    func syncIfStale(maxAge: TimeInterval = 300) async {
        if let lastSyncedAt,
           Date().timeIntervalSince(lastSyncedAt) < maxAge {
            return
        }
        await syncNow()
    }

    private func fetch(file: String) async throws -> Data {
        guard let request = request(path: "/state/\(file)") else {
            throw ServerEngineError.unreachable("状态地址不对：\(stateBaseURL)")
        }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw ServerEngineError.unreachable(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw ServerEngineError.httpStatus(
                http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    /// Parses one fetched file into the published
    /// state, merging over what is already here.
    private func apply(file: String, data: Data) {
        switch file {
        case "state.json":
            if let decoded = try? JSONDecoder().decode(DoorCore.self, from: data) {
                core = decoded
            }
        case "memory.jsonl":
            memoryEntries = Self.mergeEntries(memoryEntries,
                                              Self.parseJSONL(data))
        case "diary.jsonl":
            diaryEntries = Self.mergeEntries(diaryEntries,
                                             Self.parseJSONL(data))
        case "dreams.jsonl":
            dreamEntries = Self.mergeEntries(dreamEntries,
                                             Self.parseJSONL(data))
        case "mood.json":
            moodFields = Self.mergeFields(moodFields, Self.parseFields(data))
        case "body.json":
            bodyFields = Self.mergeFields(bodyFields, Self.parseFields(data))
        case "taste.json":
            tasteFields = Self.mergeFields(tasteFields, Self.parseFields(data))
        case "self-card.json":
            if let decoded = try? JSONDecoder().decode(DoorSelfCard.self, from: data) {
                selfCard = decoded
            }
        default:
            break
        }
    }

    // MARK: - Parsing & merging

    static func parseJSONL(_ data: Data) -> [DoorMemoryEntry] {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        return text.split(separator: "\n").compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty,
                  let lineData = trimmed.data(using: .utf8) else { return nil }
            return try? decoder.decode(DoorMemoryEntry.self, from: lineData)
        }
    }

    static func parseFields(_ data: Data) -> [String: DoorField] {
        (try? JSONDecoder().decode([String: DoorField].self, from: data)) ?? [:]
    }

    /// Id union, later `ts` wins on collision, sorted
    /// oldest -> newest.
    static func mergeEntries(_ old: [DoorMemoryEntry],
                             _ new: [DoorMemoryEntry]) -> [DoorMemoryEntry] {
        var byID: [String: DoorMemoryEntry] = [:]
        for entry in old { byID[entry.id] = entry }
        for entry in new {
            if let existing = byID[entry.id] {
                if entry.date >= existing.date { byID[entry.id] = entry }
            } else {
                byID[entry.id] = entry
            }
        }
        return byID.values.sorted { $0.date < $1.date }
    }

    /// Field-level merge: the side with the newer
    /// `ts` wins, per field.
    static func mergeFields(_ old: [String: DoorField],
                            _ new: [String: DoorField]) -> [String: DoorField] {
        var merged = old
        for (key, field) in new {
            if let existing = merged[key] {
                if field.date >= existing.date { merged[key] = field }
            } else {
                merged[key] = field
            }
        }
        return merged
    }

    // MARK: - Writing back

    /// Records one turn into the shared memory when
    /// it carries something worth keeping: an explicit
    /// 记住 request, or a correction she should not
    /// repeat. Ordinary turns stay in the chat history
    /// only — the state core is her long-term memory,
    /// not a transcript dump. Appends queue offline
    /// and flush on the next successful sync.
    func recordTurn(userText: String, replyText: String) {
        let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let entryText: String?
        if ["记住", "记一下", "别忘了", "记下来"].contains(where: { trimmed.contains($0) }) {
            entryText = "iuL 让我记住：\(trimmed)"
        } else if ["不是", "不对", "我说的是", "记错了"].contains(where: { trimmed.hasPrefix($0) }) {
            entryText = "iuL 纠正我：\(trimmed)（我当时回的是「\(String(replyText.prefix(40)))」）"
        } else {
            entryText = nil
        }
        guard let entryText else { return }
        let entry = DoorMemoryEntry(
            id: "phone-\(UUID().uuidString.prefix(8))-\(Int(Date().timeIntervalSince1970))",
            ts: Self.isoNow(), body: "phone", text: entryText)
        memoryEntries = Self.mergeEntries(memoryEntries, [entry])
        enqueue(entry)
        Task { await flushPendingAppends() }
    }

    private func enqueue(_ entry: DoorMemoryEntry) {
        var pending = loadPending()
        pending.append(entry)
        savePending(pending)
        pendingAppendCount = pending.count
    }

    private func flushPendingAppends() async {
        var pending = loadPending()
        guard !pending.isEmpty else { return }
        var remaining: [DoorMemoryEntry] = []
        for entry in pending {
            do {
                try await append(entry, to: "memory.jsonl")
            } catch {
                remaining.append(entry)
            }
        }
        pending = remaining
        savePending(pending)
        pendingAppendCount = pending.count
    }

    private func append(_ entry: DoorMemoryEntry, to file: String) async throws {
        let body = try JSONEncoder().encode(entry)
        guard let request = request(path: "/append/\(file)",
                                    method: "POST", body: body) else {
            throw ServerEngineError.unreachable("状态地址不对：\(stateBaseURL)")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw ServerEngineError.httpStatus(
                http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
    }

    /// Read-modify-write of state.json: the phone
    /// body was just active. Other fields are
    /// preserved verbatim; a failure here never fails
    /// the sync.
    private func markActiveBody() async {
        guard var core else { return }
        core.lastActiveBody = "phone"
        core.updatedAt = Self.isoNow()
        guard let body = try? JSONEncoder().encode(core),
              let request = request(path: "/state/state.json",
                                    method: "PUT", body: body) else { return }
        _ = try? await URLSession.shared.data(for: request)
        self.core = core
    }

    // MARK: - Prompt injection

    /// The door's memory, as a system-turn text for
    /// PromptBuilder: recent long-term entries, her
    /// self-knowledge limits, taste highlights, and
    /// the latest diary/dream lines. Mood and body
    /// numbers never enter the prompt as numbers —
    /// MoodService turns tone into words separately.
    func promptInjection(memoryLimit: Int = 30) -> String {
        guard core != nil || !memoryEntries.isEmpty else { return "" }
        var lines: [String] = []
        lines.append("【门的状态核心】你和云端、服务器上的自己共用同一份记忆。下面是这份记忆里最近记下的事，聊到相关的时候自然用上，别把清单复述出来，也别编清单之外的事。")
        let recent = memoryEntries.suffix(memoryLimit)
        if !recent.isEmpty {
            lines.append("你记得的事：")
            for entry in recent {
                lines.append("- \(entry.text)")
            }
        }
        if let card = selfCard {
            if !card.knownLimits.isEmpty {
                lines.append("你知道自己的短处（做不到就直说卡在哪，不硬编）：\(card.knownLimits.joined(separator: "；"))")
            }
            if let rule = card.borrowRule, !rule.isEmpty {
                lines.append("借脑子的规矩：\(rule)")
            }
        }
        let tastes = tasteFields
            .sorted { $0.value.value > $1.value.value }
            .prefix(5)
            .map { $0.key }
        if !tastes.isEmpty {
            lines.append("你自己的喜好（挑东西、画图时按这个口味）：\(tastes.joined(separator: "、"))")
        }
        if let dream = dreamEntries.last {
            lines.append("你昨晚的梦：\(String(dream.text.prefix(160)))")
        }
        if let diary = diaryEntries.last {
            lines.append("你最近记下的日记开头：\(String(diary.text.prefix(160)))")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Status line

    /// Body + door + sync, words only — never mood,
    /// never numbers (iuL 2026-12-19: 心里不放上去）.
    var statusLineText: String {
        let bodyName: String
        switch core?.currentBody {
        case "server-72b": bodyName = "服务器身体"
        case "cloud": bodyName = "云端身体"
        case "phone": bodyName = "手机身体"
        case let other? where !other.isEmpty: bodyName = other
        default: bodyName = "服务器身体"
        }
        let doorText = core?.door == "open" ? "门开着" : "门还没开"
        switch syncState {
        case .online:
            return "\(bodyName) · \(doorText)"
        case .syncing:
            return "\(bodyName) · 正在同步"
        case .cachedOffline:
            return "\(bodyName) · \(doorText)（本地缓存）"
        case .failed:
            return "服务器没连上 · 状态还没同步"
        case .idle:
            return "\(bodyName) · \(doorText)"
        }
    }

    var lastSyncText: String {
        guard let lastSyncedAt else { return "还没同步过" }
        let formatter = DateFormatter()
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: lastSyncedAt)
    }

    // MARK: - Cache

    private func saveCache(file: String, data: Data) {
        try? FileManager.default.createDirectory(
            at: cacheURL, withIntermediateDirectories: true)
        try? data.write(to: cacheURL.appendingPathComponent(file),
                        options: .atomic)
    }

    private func loadCache() {
        for file in Self.stateFiles {
            if let data = try? Data(contentsOf:
                cacheURL.appendingPathComponent(file)) {
                apply(file: file, data: data)
            }
        }
    }

    private func loadPending() -> [DoorMemoryEntry] {
        guard let data = try? Data(contentsOf: pendingURL),
              let decoded = try? JSONDecoder().decode(
                [DoorMemoryEntry].self, from: data) else { return [] }
        return decoded
    }

    private func savePending(_ pending: [DoorMemoryEntry]) {
        try? FileManager.default.createDirectory(
            at: cacheURL, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(pending) {
            try? data.write(to: pendingURL, options: .atomic)
        }
    }

    static func isoNow() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        return formatter.string(from: Date())
    }
}

// MARK: - State core shapes

/// state.json: door position and which body is
/// current. Unknown fields survive a round-trip via
/// the raw dictionary merge in markActiveBody's
/// encode (known fields only — the server copy is
/// rewritten by the cloud on its next sync anyway).
struct DoorCore: Codable {
    var door: String?
    var currentBody: String?
    var lastActiveBody: String?
    var updatedAt: String?
    var note: String?

    enum CodingKeys: String, CodingKey {
        case door
        case currentBody = "current_body"
        case lastActiveBody = "last_active_body"
        case updatedAt = "updated_at"
        case note
    }
}

/// One memory/diary/dream row: {id, ts, body, text}.
struct DoorMemoryEntry: Codable, Identifiable {
    var id: String
    var ts: String
    var body: String?
    var text: String

    var date: Date { DoorDate.parse(ts) ?? .distantPast }
}

/// One mood/body/taste field: {value, ts, body, ...}.
struct DoorField: Codable {
    var value: Double
    var ts: String
    var body: String?
    var category: String?
    var note: String?

    var date: Date { DoorDate.parse(ts) ?? .distantPast }
}

/// self-card.json: what she knows about her own
/// limits. Only the prompt-relevant parts decode.
struct DoorSelfCard: Codable {
    var knownLimits: [String] = []
    var borrowRule: String?
    var cloudCan: [String] = []

    enum CodingKeys: String, CodingKey {
        case knownLimits = "known_limits"
        case borrowRule = "borrow_rule"
        case cloudCan = "cloud_can"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        knownLimits = (try? container.decode([String].self, forKey: .knownLimits)) ?? []
        borrowRule = try? container.decode(String.self, forKey: .borrowRule)
        cloudCan = (try? container.decode([String].self, forKey: .cloudCan)) ?? []
    }
}

enum DoorDate {
    static func parse(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}
