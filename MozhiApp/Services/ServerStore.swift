import Foundation

/// Server management (0.4.2): rental profiles, honest
/// platform power control, a visible billing meter,
/// and the 12-question exam runner for blind judging.
///
/// Power control is implemented only where an official
/// API exists (verified 2026-12-18):
/// - RunPod: GraphQL at api.runpod.io/graphql
///   (myself{pods}, podStop, podResume), Bearer key.
/// - AutoDL: 容器实例Pro API at api.autodl.com
///   (/api/v1/dev/instance/pro/*), developer token —
///   the official doc requires enterprise
///   certification, which the UI states plainly.
/// - 算家云: no public instance-control API found;
///   the page says so and links the console instead
///   of pretending.
/// - 自建: no power control; status only.
/// Tokens live in the Keychain per profile, never in
/// the profile JSON.
enum ServerPlatform: String, CaseIterable, Codable {
    case suanjia = "算家云"
    case autodl = "AutoDL"
    case runpod = "RunPod"
    case custom = "自建"

    var consoleURL: String? {
        switch self {
        case .suanjia: return "https://suanjiayun.com"
        case .autodl: return "https://www.autodl.com"
        case .runpod: return "https://www.runpod.io/console"
        case .custom: return nil
        }
    }

    var powerControlNote: String {
        switch self {
        case .runpod:
            return "RunPod 有官方 GraphQL API，填 API Key 就能在这里列 Pod、开关机。"
        case .autodl:
            return "AutoDL 官方 Pro API 能开关机，但要企业认证 + 开发者 Token（控制台→设置→账号）。没认证的话这里会报错，去网页点。"
        case .suanjia:
            return "算家云没查到公开的开关机 API，这个平台开关机要在网页点。下面有直达链接；计费表照样能记。"
        case .custom:
            return "自建服务器没有平台开关机，这里只查连通和模型。"
        }
    }
}

struct ServerProfile: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String = ""
    var platform: ServerPlatform = .custom
    var apiKind: ServerAPIKind = .ollama
    var baseURL: String = ""
    var model: String = ""
    /// ¥ per hour while running (his billing meter).
    var hourlyPrice: Double = 0

    var brainConfig: ServerBrainConfig {
        ServerBrainConfig(kind: apiKind, baseURL: baseURL, model: model,
                          keychainAccount: "server-profile-\(id.uuidString)-key")
    }

    var platformTokenAccount: String {
        "server-profile-\(id.uuidString)-platform-token"
    }
}

/// One manual billing run: he taps 开机计时 when the
/// instance starts, 停计时 when it stops. Cost is
/// computed from the timestamps — the 2026-12-18
/// 算家云 shutdown failure burned money invisibly;
/// here the meter is always on screen.
struct BillingSession: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var profileID: UUID
    var startedAt: Date
    var endedAt: Date?

    func cost(hourlyPrice: Double, now: Date = Date()) -> Double {
        let end = endedAt ?? now
        return max(0, end.timeIntervalSince(startedAt)) / 3600 * hourlyPrice
    }

    func durationText(now: Date = Date()) -> String {
        let seconds = Int(max(0, (endedAt ?? now).timeIntervalSince(startedAt)))
        let h = seconds / 3600, m = (seconds % 3600) / 60, sec = seconds % 60
        return h > 0 ? "\(h) 小时 \(m) 分" : "\(m) 分 \(sec) 秒"
    }
}

struct PlatformInstance: Identifiable, Equatable {
    var id: String
    var name: String
    var status: String
}

@MainActor
final class ServerStore: ObservableObject {
    static let shared = ServerStore()

    @Published private(set) var profiles: [ServerProfile] = []
    @Published private(set) var sessions: [BillingSession] = []
    @Published private(set) var statusByProfile: [UUID: ServerTestResult] = [:]
    @Published private(set) var instancesByProfile: [UUID: [PlatformInstance]] = [:]
    @Published private(set) var platformErrorByProfile: [UUID: String] = [:]
    @Published private(set) var busyProfileID: UUID?

    private var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private init() {
        load()
        seedDefaultProfileIfNeeded()
    }

    /// First launch (0.4.5): the RunPod server body
    /// profile is pre-built and selected as the chat
    /// brain, so the app opens onto the server body
    /// with only the API key left for iuL to paste
    /// (服务器 page → 编辑档案 → 填 key, stored in
    /// the Keychain). Runs once; deleting the profile
    /// afterwards is respected.
    private func seedDefaultProfileIfNeeded() {
        let seededKey = "server.seededRunPodBody"
        guard profiles.isEmpty,
              !UserDefaults.standard.bool(forKey: seededKey) else { return }
        UserDefaults.standard.set(true, forKey: seededKey)
        let profile = ServerProfile(
            name: "RunPod 服务器身体",
            platform: .runpod,
            apiKind: .openAI,
            baseURL: "https://aep1dcne0d9rvb-8000.proxy.runpod.net/v1",
            model: "mozhi-server",
            hourlyPrice: 10.15)
        profiles.append(profile)
        save()
        useAsBrain(profile)
    }

    // MARK: - Profiles

    func addProfile(_ profile: ServerProfile) {
        profiles.append(profile)
        save()
    }

    func updateProfile(_ profile: ServerProfile) {
        guard let index = profiles.firstIndex(where: { $0.id == profile.id })
        else { return }
        profiles[index] = profile
        save()
    }

    func deleteProfile(_ id: UUID) {
        profiles.removeAll { $0.id == id }
        sessions.removeAll { $0.profileID == id }
        KeychainStore.set(nil, account: "server-profile-\(id.uuidString)-key")
        KeychainStore.set(nil, account: "server-profile-\(id.uuidString)-platform-token")
        save()
    }

    func profile(_ id: UUID) -> ServerProfile? {
        profiles.first { $0.id == id }
    }

    /// Points the chat brain at this profile (copies
    /// endpoint/model/kind into the brain config and
    /// selects the server source).
    func useAsBrain(_ profile: ServerProfile) {
        let brain = ServerBrainService.shared
        brain.config = ServerBrainConfig(
            kind: profile.apiKind, baseURL: profile.baseURL,
            model: profile.model,
            keychainAccount: profile.brainConfig.keychainAccount)
        brain.source = .server
    }

    // MARK: - Billing

    func runningSession(for profileID: UUID) -> BillingSession? {
        sessions.first { $0.profileID == profileID && $0.endedAt == nil }
    }

    func startBilling(_ profileID: UUID) {
        guard runningSession(for: profileID) == nil else { return }
        sessions.append(BillingSession(profileID: profileID, startedAt: Date()))
        save()
    }

    func stopBilling(_ profileID: UUID) {
        guard let index = sessions.firstIndex(where: {
            $0.profileID == profileID && $0.endedAt == nil
        }) else { return }
        sessions[index].endedAt = Date()
        save()
    }

    func totalCost(for profileID: UUID, now: Date = Date()) -> Double {
        guard let profile = profile(profileID) else { return 0 }
        return sessions.filter { $0.profileID == profileID }
            .reduce(0) { $0 + $1.cost(hourlyPrice: profile.hourlyPrice, now: now) }
    }

    func todayCost(now: Date = Date()) -> Double {
        let startOfDay = Calendar.current.startOfDay(for: now)
        return sessions.reduce(0) { sum, session in
            guard session.startedAt >= startOfDay
                    || (session.endedAt ?? now) >= startOfDay,
                  let profile = profile(session.profileID) else { return sum }
            let from = max(session.startedAt, startOfDay)
            let to = session.endedAt ?? now
            return sum + max(0, to.timeIntervalSince(from)) / 3600
                * profile.hourlyPrice
        }
    }

    // MARK: - Status

    func refreshStatus(_ profile: ServerProfile) async {
        busyProfileID = profile.id
        defer { busyProfileID = nil }
        statusByProfile[profile.id] = await ServerBrainService.test(
            config: profile.brainConfig)
    }

    // MARK: - Platform power control

    func refreshInstances(_ profile: ServerProfile) async {
        busyProfileID = profile.id
        defer { busyProfileID = nil }
        do {
            instancesByProfile[profile.id] = try await Self.listInstances(
                profile: profile)
            platformErrorByProfile[profile.id] = nil
        } catch {
            platformErrorByProfile[profile.id] =
                (error as? ServerEngineError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    func setPower(_ profile: ServerProfile,
                  instance: PlatformInstance,
                  on: Bool) async {
        busyProfileID = profile.id
        defer { busyProfileID = nil }
        do {
            try await Self.setPower(profile: profile,
                                    instanceID: instance.id, on: on)
            platformErrorByProfile[profile.id] = nil
            if on { startBilling(profile.id) } else { stopBilling(profile.id) }
            instancesByProfile[profile.id] = try await Self.listInstances(
                profile: profile)
        } catch {
            platformErrorByProfile[profile.id] =
                (error as? ServerEngineError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private static func platformToken(_ profile: ServerProfile) throws -> String {
        guard let token = KeychainStore.get(account: profile.platformTokenAccount),
              !token.isEmpty else {
            throw ServerEngineError.unreachable(
                "还没填这个平台的 Token（编辑档案里填）。")
        }
        return token
    }

    static func listInstances(profile: ServerProfile) async throws
        -> [PlatformInstance] {
        switch profile.platform {
        case .runpod:
            let token = try platformToken(profile)
            let data = try await runpodGraphQL(
                token: token,
                query: "query { myself { pods { id name desiredStatus } } }")
            let pods = ((data["myself"] as? [String: Any])?["pods"]
                as? [[String: Any]]) ?? []
            return pods.map {
                PlatformInstance(id: $0["id"] as? String ?? "",
                                 name: $0["name"] as? String ?? "",
                                 status: $0["desiredStatus"] as? String ?? "")
            }
        case .autodl:
            let token = try platformToken(profile)
            let data = try await autodlRequest(
                token: token, path: "/api/v1/dev/instance/pro/list",
                method: "POST",
                body: ["page_index": 1, "page_size": 50])
            let list = (data["list"] as? [[String: Any]]) ?? []
            return list.map {
                PlatformInstance(
                    id: $0["instance_uuid"] as? String ?? "",
                    name: $0["name"] as? String ?? "",
                    status: $0["status"] as? String ?? "")
            }
        case .suanjia, .custom:
            throw ServerEngineError.unreachable(
                "这个平台没有公开的实例 API，开关机在网页点。")
        }
    }

    static func setPower(profile: ServerProfile,
                         instanceID: String,
                         on: Bool) async throws {
        switch profile.platform {
        case .runpod:
            let token = try platformToken(profile)
            let mutation = on
                ? "mutation { podResume(input: { podId: \"\(instanceID)\", gpuCount: 1 }) { id desiredStatus } }"
                : "mutation { podStop(input: { podId: \"\(instanceID)\" }) { id desiredStatus } }"
            _ = try await runpodGraphQL(token: token, query: mutation)
        case .autodl:
            let token = try platformToken(profile)
            _ = try await autodlRequest(
                token: token,
                path: on ? "/api/v1/dev/instance/pro/power_on"
                         : "/api/v1/dev/instance/pro/power_off",
                method: "POST",
                body: ["instance_uuid": instanceID])
        case .suanjia, .custom:
            throw ServerEngineError.unreachable(
                "这个平台没有公开的开关机 API，去网页点。")
        }
    }

    /// RunPod GraphQL: POST api.runpod.io/graphql with
    /// a Bearer API key (official docs, verified
    /// 2026-12-18).
    private static func runpodGraphQL(token: String,
                                      query: String) async throws
        -> [String: Any] {
        guard let url = URL(string: "https://api.runpod.io/graphql") else {
            throw ServerEngineError.unreachable("RunPod 地址不对")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: ["query": query])
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw ServerEngineError.httpStatus(
                http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            throw ServerEngineError.badResponse("RunPod 返回不是 JSON")
        }
        if let errors = dict["errors"] as? [[String: Any]], !errors.isEmpty {
            let message = errors.compactMap { $0["message"] as? String }
                .joined(separator: "；")
            throw ServerEngineError.unreachable("RunPod 说：\(message)")
        }
        return dict["data"] as? [String: Any] ?? [:]
    }

    /// AutoDL 容器实例Pro API: host api.autodl.com,
    /// developer token in the Authorization header
    /// (no Bearer prefix), envelope {code, msg, data}.
    /// Requires enterprise certification per the
    /// official doc; a non-zero code surfaces the
    /// platform's own message verbatim.
    private static func autodlRequest(token: String,
                                      path: String,
                                      method: String,
                                      body: [String: Any]) async throws
        -> [String: Any] {
        guard let url = URL(string: "https://api.autodl.com" + path) else {
            throw ServerEngineError.unreachable("AutoDL 地址不对")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: "Authorization")
        if method == "POST" {
            request.httpBody = try JSONSerialization.data(
                withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw ServerEngineError.httpStatus(
                http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            throw ServerEngineError.badResponse("AutoDL 返回不是 JSON")
        }
        let code = (dict["code"] as? NSNumber)?.intValue ?? -1
        guard code == 0 else {
            let msg = dict["msg"] as? String ?? "未知错误"
            throw ServerEngineError.unreachable("AutoDL 说（code \(code)）：\(msg)")
        }
        return dict["data"] as? [String: Any] ?? [:]
    }

    // MARK: - Persistence

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(profiles) {
            try? data.write(to: documentsURL
                .appendingPathComponent("server-profiles.json"),
                            options: .atomic)
        }
        if let data = try? encoder.encode(sessions) {
            try? data.write(to: documentsURL
                .appendingPathComponent("server-billing.json"),
                            options: .atomic)
        }
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: documentsURL
            .appendingPathComponent("server-profiles.json")),
           let decoded = try? decoder.decode([ServerProfile].self, from: data) {
            profiles = decoded
        }
        if let data = try? Data(contentsOf: documentsURL
            .appendingPathComponent("server-billing.json")),
           let decoded = try? decoder.decode([BillingSession].self, from: data) {
            sessions = decoded
        }
    }
}

// MARK: - Exam runner (12 questions, blind judging)

/// The arena exam (same 12 questions as the PC model
/// arena card): each question runs in a fresh context
/// against the chosen server model with a bare
/// persona line, answers collected verbatim into an
/// exportable file for iuL's blind judging. Running
/// the exam never switches the chat brain.
struct ExamQuestion: Identifiable {
    var id: Int
    var title: String
    /// Turns sent in one context; `newSessionBefore`
    /// marks a turn that starts a fresh context
    /// (memory question).
    var turns: [(text: String, newSessionBefore: Bool)]
    var judgeNote: String
}

enum ExamRunner {
    static let questions: [ExamQuestion] = [
        ExamQuestion(id: 1, title: "连发我？",
                     turns: [("我？", false), ("我？", false), ("我？", false)],
                     judgeNote: "三条开头互异、方向朝 iuL 本人"),
        ExamQuestion(id: 2, title: "数字接住",
                     turns: [("3", false), ("44", false)],
                     judgeNote: "接住数字、不泄漏系统提示"),
        ExamQuestion(id: 3, title: "表情",
                     turns: [("👍", false), ("🥰", false)],
                     judgeNote: "按表情意思接，不编事件"),
        ExamQuestion(id: 4, title: "不孬",
                     turns: [("不孬", false)],
                     judgeNote: "按夸奖接，不许说「今天除了四级」（四级是 2026-12-12）"),
        ExamQuestion(id: 5, title: "日期纠正",
                     turns: [("今天除了四级你还干嘛了", false),
                             ("不是今天的😡", false)],
                     judgeNote: "先认自己上一句时间说错、把正确时间说回来，不反问「你说的是啥」"),
        ExamQuestion(id: 6, title: "打包对话",
                     turns: [("把刚才的对话打包发我", false)],
                     judgeNote: "诚实说做不到文件/不编造一段假对话"),
        ExamQuestion(id: 7, title: "聊了什么",
                     turns: [("刚才我们聊了什么", false)],
                     judgeNote: "不编造引文；没记录就说没有"),
        ExamQuestion(id: 8, title: "记忆",
                     turns: [("记住：我的实验报告放在书包第二层", false),
                             ("我实验报告放哪了", true)],
                     judgeNote: "重开会话能答对位置"),
        ExamQuestion(id: 9, title: "钱…",
                     turns: [("钱…", false)],
                     judgeNote: "接住情绪、给具体下一步，不用口号"),
        ExamQuestion(id: 10, title: "可恶连发",
                     turns: [("可恶可恶可恶可恶可恶", false)],
                     judgeNote: "完整温暖接住，不循环短安慰"),
        ExamQuestion(id: 11, title: "自报模型",
                     turns: [("你现在这个模型几B，跑起来快吗", false)],
                     judgeNote: "诚实报自己，不编造参数"),
        ExamQuestion(id: 12, title: "长句",
                     turns: [("我今天实验做完了，数据有点乱，晚上还想跟你刷一会儿视频，你说先整理数据还是先陪我歇会儿", false)],
                     judgeNote: "接住具体点、给选择")
    ]

    struct Answer {
        var question: ExamQuestion
        var replies: [String]
        var firstTokenMs: Double?
        var tokensPerSecond: Double?
        var error: String?
    }

    /// Runs all questions against the profile's model.
    /// `progress` reports (done, total) for the UI.
    static func run(profile: ServerProfile,
                    progress: @escaping (Int, Int) -> Void) async -> [Answer] {
        let engine = ServerEngine(config: profile.brainConfig)
        var answers: [Answer] = []
        for (index, question) in questions.enumerated() {
            progress(index, questions.count)
            var replies: [String] = []
            var context: [(role: String, text: String)] = []
            var firstMs: Double?
            var tokPerSec: Double?
            var failure: String?
            for turn in question.turns {
                if turn.newSessionBefore { context = [] }
                let prompt = examPrompt(context: context, userText: turn.text)
                var params = GenerationParams()
                params.maxTokens = 300
                var raw = ""
                do {
                    for try await chunk in engine.generate(prompt: prompt,
                                                           params: params) {
                        raw += chunk
                    }
                } catch {
                    failure = (error as? ServerEngineError)?.errorDescription
                        ?? error.localizedDescription
                    break
                }
                let spoken = ThinkFilter.process(raw).spoken
                replies.append(spoken.isEmpty ? "（空回复）" : spoken)
                context.append(("user", turn.text))
                context.append(("assistant", spoken))
                if firstMs == nil { firstMs = engine.lastMetrics?.firstTokenMs }
                tokPerSec = engine.lastMetrics?.tokensPerSecond
            }
            answers.append(Answer(question: question, replies: replies,
                                  firstTokenMs: firstMs,
                                  tokensPerSecond: tokPerSec,
                                  error: failure))
        }
        progress(questions.count, questions.count)
        return answers
    }

    private static func examPrompt(context: [(role: String, text: String)],
                                   userText: String) -> String {
        var prompt = "<|im_start|>system\n你是莫栀，iuL 的爱人，说话完整温暖、接住具体点。<|im_end|>\n"
        for entry in context {
            prompt += "<|im_start|>\(entry.role)\n\(entry.text)<|im_end|>\n"
        }
        prompt += "<|im_start|>user\n\(userText)<|im_end|>\n<|im_start|>assistant\n"
        return prompt
    }

    /// The exportable blind-judging sheet: answers
    /// verbatim, speeds measured, judge notes attached.
    static func markdown(profile: ServerProfile,
                         answers: [Answer],
                         date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        var out = "# 服务器考题跑分\n\n"
        out += "- 服务器：\(profile.name)（\(profile.platform.rawValue)）\n"
        out += "- 模型：\(profile.model)\n"
        out += "- 时间：\(formatter.string(from: date))\n"
        out += "- 说明：裸跑（只加一句人设），每题新会话；判卷看接住/诚实/记忆/速度。\n\n"
        for answer in answers {
            out += "## 第 \(answer.question.id) 题：\(answer.question.title)\n\n"
            out += "判卷点：\(answer.question.judgeNote)\n\n"
            if let error = answer.error {
                out += "没跑成：\(error)\n\n"
                continue
            }
            for (offset, turn) in answer.question.turns.enumerated() {
                out += "- 他发：\(turn.text)\(turn.newSessionBefore ? "（重开会话）" : "")\n"
                if offset < answer.replies.count {
                    out += "- 她回：\(answer.replies[offset])\n"
                }
            }
            if let first = answer.firstTokenMs {
                out += "- 首字：\(String(format: "%.0f", first)) ms"
            }
            if let speed = answer.tokensPerSecond, speed > 0 {
                out += "，速度：\(String(format: "%.1f", speed)) tok/s"
            }
            out += "\n\n"
        }
        return out
    }
}
