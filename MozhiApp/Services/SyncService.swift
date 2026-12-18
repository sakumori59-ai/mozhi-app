import Foundation

/// Automatic sync with the cloud 莫栀 through the private
/// GitHub repo `sakumori59-ai/mozhi-phone` (自动同步 layer):
///
/// - Pull: on launch (and on demand) fetch `memory-pack.json`
///   from the repo; when its packVersion is higher than the
///   local pack, verify the checksum and hot-swap it in.
/// - Push: chat moments worth remembering are appended to a
///   local journal (`Documents/journal/phone-YYYYMMDD.jsonl`)
///   and uploaded to `journal/phone-YYYYMMDD.jsonl` in the
///   repo, where the cloud 莫栀 adjudicates them into the
///   next memory pack. The phone never edits long-term memory
///   directly.
///
/// The GitHub token lives in the Keychain (Settings > 自动
/// 同步）. With no token the whole layer is off and says so.
/// Every network failure is silent and retried next launch.
@MainActor
final class SyncService: ObservableObject {
    static let shared = SyncService()

    @Published private(set) var isSyncing = false
    @Published private(set) var lastSyncAt: Date?
    @Published private(set) var statusLine: String = "同步还没跑过"
    @Published private(set) var hasToken = false

    /// Fired with a plain-words line when a sync
    /// actually changed something (usage-logic
    /// round): ChatStore shows it as a centered
    /// system line in the thread. Quiet syncs stay
    /// quiet.
    var onNotice: ((String) -> Void)?

    private weak var packStore: MemoryPackStore?
    private let repoOwner = "sakumori59-ai"
    private let repoName = "mozhi-phone"
    /// Pack locations tried in order (repo root first, then
    /// the app resource path the private tree commits).
    private let packPaths = ["memory-pack.json", "MozhiApp/Resources/memory-pack.json"]
    private let lastSyncKey = "sync.lastSyncAt"

    private init() {
        hasToken = KeychainStore.get(.githubToken) != nil
        if let ts = UserDefaults.standard.object(forKey: lastSyncKey) as? Double {
            lastSyncAt = Date(timeIntervalSince1970: ts)
        }
        statusLine = hasToken ? "同步已配好，打开 app 时自动查新记忆包" : "还没填同步令牌，自动同步关着"
    }

    func configure(packStore: MemoryPackStore) {
        self.packStore = packStore
    }

    func refreshTokenState() {
        hasToken = KeychainStore.get(.githubToken) != nil
        if !hasToken {
            statusLine = "还没填同步令牌，自动同步关着"
        }
    }

    var lastSyncText: String {
        guard let lastSyncAt else { return "还没同步过" }
        return lastSyncAt.formatted(date: .abbreviated, time: .shortened)
    }

    // MARK: - Sync round trip

    /// Launch sync: pull a newer pack, push pending journal.
    /// Fire-and-forget; failures only update the status line.
    func syncOnLaunch() {
        guard hasToken else { return }
        Task { await syncNow() }
    }

    func syncNow() async {
        guard let token = KeychainStore.get(.githubToken) else {
            statusLine = "还没填同步令牌，自动同步关着"
            return
        }
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        var notes: [String] = []
        do {
            if let packNote = try await pullPack(token: token) {
                notes.append(packNote)
            }
            let pushed = try await pushJournal(token: token)
            if pushed > 0 {
                notes.append("回传了 \(pushed) 条新记的事")
            }
            lastSyncAt = Date()
            UserDefaults.standard.set(lastSyncAt!.timeIntervalSince1970, forKey: lastSyncKey)
            statusLine = notes.isEmpty ? "已是最新，同步完成" : notes.joined(separator: "；")
            if !notes.isEmpty {
                onNotice?("同步完成：" + notes.joined(separator: "；"))
            }
        } catch {
            statusLine = "这次同步没成（\(error.localizedDescription)），下次打开再试"
        }
    }

    /// Downloads the pack from the repo and hands it to the
    /// store's verified hot-swap. Returns a status note when
    /// something changed, nil when already latest.
    private func pullPack(token: String) async throws -> String? {
        guard let packStore else { return nil }
        var lastError: Error?
        for path in packPaths {
            do {
                let data = try await fetchRaw(path: path, token: token)
                switch packStore.installSyncedData(data) {
                case .updated(let version):
                    return "记忆包更新到 v\(version)"
                case .alreadyLatest:
                    return nil
                case .invalid:
                    return "仓里的记忆包校验没过，没换"
                }
            } catch {
                lastError = error
            }
        }
        if let lastError { throw lastError }
        return nil
    }

    // MARK: - Journal

    struct JournalEntry: Codable {
        var ts: String
        var kind: String
        var text: String
    }

    private var journalDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("journal", isDirectory: true)
    }

    private func journalFileName(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd"
        return "phone-\(formatter.string(from: date)).jsonl"
    }

    /// Records a chat moment worth remembering: keyword
    /// triggers on his words, or her own "记下了" judgment in
    /// the reply. Appends locally, then tries an upload when
    /// a token is configured (silent on failure).
    func maybeRecord(userText: String, replyText: String) {
        let keywords = ["记住", "别忘了", "记一下", "我喜欢", "我讨厌", "不喜欢吃",
                        "喜欢吃", "过敏", "生日", "考试", "明天", "下周", "约定",
                        "答应", "计划", "决定", "买了", "想去", "以后", "提醒我"]
        let herJudgment = ["记下了", "记着了", "我记住了", "记心里了"]
        let byKeyword = keywords.contains { userText.contains($0) }
        let byHer = herJudgment.contains { replyText.contains($0) }
        guard byKeyword || byHer else { return }

        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        let entry = JournalEntry(
            ts: formatter.string(from: Date()),
            kind: byHer ? "her-note" : "keyword",
            text: "他说：\(String(userText.prefix(120)))｜她回：\(String(replyText.prefix(160)))")
        appendJournal(entry)
        if hasToken {
            Task { await syncNow() }
        }
    }

    /// Recent journal entries as prompt text (0.3.1 local
    /// recall): what he told the phone 莫栀 to remember is
    /// usable by her immediately on the phone, not only
    /// after the cloud merges it into the next pack. Newest
    /// last, capped so the tail stays small.
    func recentJournalText(limit: Int = 8) -> String {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: journalDirectory, includingPropertiesForKeys: nil) else { return "" }
        let decoder = JSONDecoder()
        var entries: [JournalEntry] = []
        for file in files.filter({ $0.lastPathComponent.hasPrefix("phone-") && $0.pathExtension == "jsonl" })
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") {
                if let entry = try? decoder.decode(JournalEntry.self, from: Data(line.utf8)) {
                    entries.append(entry)
                }
            }
        }
        let recent = entries.suffix(limit)
        guard !recent.isEmpty else { return "" }
        let lines = recent.map { "- \($0.text)" }
        return String(lines.joined(separator: "\n").prefix(600))
    }

    /// How many moments she journaled today (0.4.4
    /// status page): non-empty lines in today's
    /// phone journal file. No file yet = 0.
    func todayJournalCount() -> Int {
        let url = journalDirectory
            .appendingPathComponent(journalFileName())
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            return 0
        }
        return text.split(separator: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .count
    }

    private func appendJournal(_ entry: JournalEntry) {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(entry),
              let line = String(data: data, encoding: .utf8) else { return }
        try? FileManager.default.createDirectory(at: journalDirectory,
                                                 withIntermediateDirectories: true)
        let url = journalDirectory.appendingPathComponent(journalFileName())
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data((line + "\n").utf8))
            try? handle.close()
        } else {
            try? Data((line + "\n").utf8).write(to: url)
        }
    }

    /// Upload state: per journal file, how many lines the repo
    /// already has. Kept beside the journal files.
    private var uploadStateURL: URL {
        journalDirectory.appendingPathComponent(".upload-state.json")
    }

    private func loadUploadState() -> [String: Int] {
        guard let data = try? Data(contentsOf: uploadStateURL),
              let decoded = try? JSONDecoder().decode([String: Int].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveUploadState(_ state: [String: Int]) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: uploadStateURL, options: .atomic)
    }

    /// Pushes pending journal lines file by file. Each file's
    /// remote content is fetched, new lines appended, and the
    /// merged file PUT back with its sha — safe to retry.
    private func pushJournal(token: String) async throws -> Int {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: journalDirectory, includingPropertiesForKeys: nil) else {
            return 0
        }
        var state = loadUploadState()
        var pushedTotal = 0
        // Learn journals (0.3.7) ride the same push:
        // corrections, misses, patterns and local rules
        // go to journal/learn-YYYYMMDD.jsonl in the repo
        // for the cloud distillation, no new channel.
        for file in files where (file.lastPathComponent.hasPrefix("phone-")
            || file.lastPathComponent.hasPrefix("learn-"))
            && file.pathExtension == "jsonl" {
            let name = file.lastPathComponent
            guard let localText = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let localLines = localText.split(separator: "\n").map(String.init)
            let uploaded = state[name] ?? 0
            guard localLines.count > uploaded else { continue }
            let pending = Array(localLines[uploaded...])

            let remotePath = "journal/\(name)"
            let remote = try await fetchContents(path: remotePath, token: token)
            var mergedLines: [String] = []
            if let remote, let remoteText = String(data: remote.data, encoding: .utf8) {
                mergedLines = remoteText.split(separator: "\n").map(String.init)
            }
            // Avoid duplicating lines a previous partial upload
            // already landed.
            for line in pending where !mergedLines.contains(line) {
                mergedLines.append(line)
            }
            let merged = mergedLines.joined(separator: "\n") + "\n"
            try await putContents(path: remotePath, text: merged,
                                  sha: remote?.sha, token: token,
                                  message: "phone journal \(name)")
            state[name] = localLines.count
            pushedTotal += pending.count
        }
        if pushedTotal > 0 {
            saveUploadState(state)
        }
        return pushedTotal
    }

    // MARK: - GitHub contents API

    private enum SyncError: LocalizedError {
        case http(Int)
        case badResponse
        var errorDescription: String? {
            switch self {
            case .http(let code): return "GitHub 返回 \(code)"
            case .badResponse: return "GitHub 响应看不懂"
            }
        }
    }

    private func request(path: String, token: String,
                         accept: String) -> URLRequest? {
        guard let url = URL(string: "https://api.github.com/repos/\(repoOwner)/\(repoName)/contents/\(path)?ref=main") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.timeoutInterval = 30
        return request
    }

    private func fetchRaw(path: String, token: String) async throws -> Data {
        guard let request = request(path: path, token: token,
                                    accept: "application/vnd.github.raw+json") else {
            throw SyncError.badResponse
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SyncError.badResponse }
        guard http.statusCode == 200 else { throw SyncError.http(http.statusCode) }
        return data
    }

    private struct ContentsFile {
        var data: Data
        var sha: String
    }

    /// nil when the file does not exist yet (404).
    private func fetchContents(path: String, token: String) async throws -> ContentsFile? {
        guard let request = request(path: path, token: token,
                                    accept: "application/vnd.github+json") else {
            throw SyncError.badResponse
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SyncError.badResponse }
        if http.statusCode == 404 { return nil }
        guard http.statusCode == 200 else { throw SyncError.http(http.statusCode) }
        struct Payload: Decodable {
            var content: String
            var sha: String
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              let decoded = Data(base64Encoded: payload.content
                                 .replacingOccurrences(of: "\n", with: "")) else {
            throw SyncError.badResponse
        }
        return ContentsFile(data: decoded, sha: payload.sha)
    }

    private func putContents(path: String, text: String, sha: String?,
                             token: String, message: String) async throws {
        guard let url = URL(string: "https://api.github.com/repos/\(repoOwner)/\(repoName)/contents/\(path)") else {
            throw SyncError.badResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.timeoutInterval = 30
        var body: [String: Any] = [
            "message": message,
            "content": Data(text.utf8).base64EncodedString(),
            "branch": "main"
        ]
        if let sha { body["sha"] = sha }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SyncError.badResponse }
        guard http.statusCode == 200 || http.statusCode == 201 else {
            throw SyncError.http(http.statusCode)
        }
    }
}
