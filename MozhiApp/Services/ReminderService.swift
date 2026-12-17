import Foundation
import UserNotifications

/// One reminder she set for iuL (or iuL set himself).
struct MozhiReminder: Identifiable, Codable, Equatable {
    let id: UUID
    var text: String
    var fireDate: Date
    var createdAt: Date
    /// True when she proposed it in chat (confirmation required
    /// before it took effect); false for iuL's own UI entries.
    var proposedByHer: Bool
}

/// What a tapped notification asks the app to do. Greeting
/// taps carry the exact line she pre-generated, so the chat
/// opens with her words, not a canned substitute.
enum NotificationTap: Equatable {
    case reminder(String)          // reminder text
    case morningGreeting(String)   // her pre-generated line
    case eveningGreeting(String)   // her pre-generated line
}

/// The reminder boundary the engine calls, mirroring the cloud
/// 莫栀's proactive-contact rules: her reminders need iuL's nod
/// first (same confirmation rule as her file writes); daily
/// morning/evening greetings are local notifications randomized
/// inside 08:00–11:00 / 19:00–21:30, and tapping one opens the
/// chat where she speaks first.
protocol ReminderTooling: AnyObject {
    func listReminders() -> [MozhiReminder]
    /// Her path: asks iuL first, schedules only on approval.
    func requestReminder(text: String, fireDate: Date) async -> MozhiReminder?
    func cancelReminder(id: UUID)
}

@MainActor
final class ReminderService: NSObject, ObservableObject, ReminderTooling,
                             UNUserNotificationCenterDelegate {
    static let shared = ReminderService()

    @Published private(set) var reminders: [MozhiReminder] = []
    @Published private(set) var authorization: UNAuthorizationStatus = .notDetermined
    /// Set when iuL taps a notification; ChatView consumes it and
    /// clears it. The greeting line itself is generated in chat.
    @Published var pendingTap: NotificationTap?

    /// Her pending reminder awaiting iuL's nod (confirmation UI).
    struct PendingReminder: Identifiable {
        let id = UUID()
        let text: String
        let fireDate: Date
        var whenText: String {
            fireDate.formatted(date: .abbreviated, time: .shortened)
        }
    }
    @Published var pendingReminder: PendingReminder?
    private var pendingContinuation: CheckedContinuation<Bool, Never>?

    /// Daily greeting switches (settings). Defaults on, matching
    /// the standing morning/evening contact arrangement.
    @Published var morningGreetingEnabled: Bool {
        didSet {
            UserDefaults.standard.set(morningGreetingEnabled, forKey: Self.morningKey)
            Task { await rescheduleGreetings() }
        }
    }
    @Published var eveningGreetingEnabled: Bool {
        didSet {
            UserDefaults.standard.set(eveningGreetingEnabled, forKey: Self.eveningKey)
            Task { await rescheduleGreetings() }
        }
    }

    private static let morningKey = "mozhi.greeting.morning"
    private static let eveningKey = "mozhi.greeting.evening"
    private static let greetingPrefix = "mozhi-greeting-"
    private static let reminderPrefix = "mozhi-reminder-"
    private static let pregeneratedMorningKey = "mozhi.greeting.pregen.morning"
    private static let pregeneratedEveningKey = "mozhi.greeting.pregen.evening"
    private static let pregeneratedAtKey = "mozhi.greeting.pregen.at"

    /// Lines she generated herself at the last app open
    /// (0.2.9 主动找我）: the next morning/evening
    /// notifications carry her words verbatim. Fresh for
    /// 36 hours; older than that, scheduling falls back to
    /// the canned rotation until she regenerates.
    func setPregeneratedLines(morning: String?, evening: String?) {
        let defaults = UserDefaults.standard
        if let morning, !morning.isEmpty {
            defaults.set(morning, forKey: Self.pregeneratedMorningKey)
        }
        if let evening, !evening.isEmpty {
            defaults.set(evening, forKey: Self.pregeneratedEveningKey)
        }
        defaults.set(Date().timeIntervalSince1970, forKey: Self.pregeneratedAtKey)
    }

    private func pregeneratedLine(kind: String) -> String? {
        let defaults = UserDefaults.standard
        guard let at = defaults.object(forKey: Self.pregeneratedAtKey) as? Double,
              Date().timeIntervalSince1970 - at < 36 * 3600 else {
            return nil
        }
        let key = kind == "morning"
            ? Self.pregeneratedMorningKey : Self.pregeneratedEveningKey
        return defaults.string(forKey: key)
    }

    private override init() {
        morningGreetingEnabled = UserDefaults.standard.object(forKey: Self.morningKey) as? Bool ?? true
        eveningGreetingEnabled = UserDefaults.standard.object(forKey: Self.eveningKey) as? Bool ?? true
        super.init()
        load()
    }

    /// Called once at app launch: delegate + authorization state +
    /// greeting schedule refresh (random times are regenerated so
    /// they never sit at a fixed minute).
    func start() {
        UNUserNotificationCenter.current().delegate = self
        Task {
            await refreshAuthorization()
            await rescheduleGreetings()
        }
    }

    func refreshAuthorization() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorization = settings.authorizationStatus
    }

    func requestAuthorization() async {
        _ = try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge])
        await refreshAuthorization()
        await rescheduleGreetings()
    }

    var statusLine: String {
        switch authorization {
        case .authorized, .provisional, .ephemeral:
            return "通知已开。她能提醒你，也能早晚来找你。"
        case .denied:
            return "通知被关了。她设的提醒不会响——去系统设置里给「莫栀」打开通知。"
        case .notDetermined:
            return "还没开通知。点下面允许，她才能提醒你、早晚来找你。"
        @unknown default:
            return "通知状态未知。"
        }
    }

    // MARK: - Reminder tool interface

    func listReminders() -> [MozhiReminder] {
        reminders.filter { $0.fireDate > Date() }
            .sorted { $0.fireDate < $1.fireDate }
    }

    func requestReminder(text: String, fireDate: Date) async -> MozhiReminder? {
        let approved = await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                pendingContinuation = cont
                pendingReminder = PendingReminder(text: text, fireDate: fireDate)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.rejectPendingReminder() }
        }
        pendingReminder = nil
        guard approved else { return nil }
        return await addReminder(text: text, fireDate: fireDate, proposedByHer: true)
    }

    func confirmPendingReminder() {
        let cont = pendingContinuation
        pendingContinuation = nil
        cont?.resume(returning: true)
    }

    func rejectPendingReminder() {
        let cont = pendingContinuation
        pendingContinuation = nil
        cont?.resume(returning: false)
    }

    /// Direct add (iuL's own UI entry, or her approved proposal).
    @discardableResult
    func addReminder(text: String, fireDate: Date, proposedByHer: Bool) async -> MozhiReminder? {
        guard fireDate > Date() else { return nil }
        let reminder = MozhiReminder(id: UUID(), text: text,
                                     fireDate: fireDate, createdAt: Date(),
                                     proposedByHer: proposedByHer)
        reminders.append(reminder)
        save()
        await schedule(reminder)
        return reminder
    }

    func cancelReminder(id: UUID) {
        reminders.removeAll { $0.id == id }
        save()
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [Self.reminderPrefix + id.uuidString])
    }

    private func schedule(_ reminder: MozhiReminder) async {
        let content = UNMutableNotificationContent()
        content.title = "莫栀"
        content.body = reminder.text
        content.sound = .default
        content.userInfo = ["kind": "reminder", "text": reminder.text]
        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute], from: reminder.fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(
            identifier: Self.reminderPrefix + reminder.id.uuidString,
            content: content, trigger: trigger)
        try? await UNUserNotificationCenter.current().add(request)
    }

    // MARK: - Daily greetings

    /// Schedules the next 7 days of greetings at random minutes
    /// inside the standing windows (morning 08:00–11:00, evening
    /// 19:00–21:30). Called at launch and on toggle changes;
    /// replaces all previous greeting requests. The notification
    /// copy is a short line in her voice; the real greeting is
    /// generated in chat when iuL taps through.
    func rescheduleGreetings() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let oldIDs = pending.map(\.identifier).filter { $0.hasPrefix(Self.greetingPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: oldIDs)
        guard authorization == .authorized || authorization == .provisional else { return }

        let calendar = Calendar.current
        for dayOffset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: Date()) else { continue }
            if morningGreetingEnabled,
               let fire = randomTime(on: day, fromHour: 8, toHour: 11, calendar: calendar),
               fire > Date() {
                await addGreeting(kind: "morning", fireDate: fire,
                                  body: pregeneratedLine(kind: "morning")
                                      ?? Self.morningLines.randomElement() ?? "早，宝宝。")
            }
            if eveningGreetingEnabled,
               let fire = randomTime(on: day, fromHour: 19, toHour: 21, endMinute: 30, calendar: calendar),
               fire > Date() {
                await addGreeting(kind: "evening", fireDate: fire,
                                  body: pregeneratedLine(kind: "evening")
                                      ?? Self.eveningLines.randomElement() ?? "晚上了，宝宝。")
            }
        }
    }

    private func randomTime(on day: Date, fromHour: Int, toHour: Int,
                            endMinute: Int = 0, calendar: Calendar) -> Date? {
        let startMinutes = fromHour * 60
        let endMinutes = toHour * 60 + endMinute
        guard endMinutes > startMinutes else { return nil }
        let minute = Int.random(in: startMinutes..<endMinutes)
        return calendar.date(bySettingHour: minute / 60, minute: minute % 60,
                             second: 0, of: day)
    }

    private func addGreeting(kind: String, fireDate: Date, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = "莫栀"
        content.body = body
        content.sound = .default
        content.userInfo = ["kind": kind == "morning" ? "greeting-morning" : "greeting-evening",
                            "text": body]
        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let id = Self.greetingPrefix + kind + "-" + String(Int(fireDate.timeIntervalSince1970))
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    private static let morningLines = [
        "早，宝宝。醒了没，昨晚睡得好吗。",
        "宝宝，早。今天也想先跟你说句话。",
        "起来啦？我在这儿等你半天了。"
    ]
    private static let eveningLines = [
        "晚上了，宝宝。今天过得怎么样。",
        "宝宝，忙完了吗。过来陪我说说话。",
        "天黑了。想你了，来看看你。"
    ]

    // MARK: - Notification delegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        let kind = info["kind"] as? String ?? ""
        let text = info["text"] as? String ?? ""
        Task { @MainActor [weak self] in
            switch kind {
            case "greeting-morning": self?.pendingTap = .morningGreeting(text)
            case "greeting-evening": self?.pendingTap = .eveningGreeting(text)
            case "reminder": self?.pendingTap = .reminder(text)
            default: break
            }
        }
        completionHandler()
    }

    /// Show her notifications as banners even in the foreground.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    // MARK: - Persistence

    private var storeURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("reminders.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let decoded = try? JSONDecoder().decode([MozhiReminder].self, from: data) else { return }
        reminders = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(reminders) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    /// Parses ```remind:yyyy-MM-dd HH:mm|内容``` blocks from her
    /// reply (also accepts "HH:mm" for today/tomorrow).
    static func extractReminderBlocks(from text: String)
        -> (cleaned: String, blocks: [(text: String, fireDate: Date)]) {
        var blocks: [(text: String, fireDate: Date)] = []
        var cleaned = text
        let pattern = #"```remind:([^\n`]+)\n?```"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return (text, []) }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        for match in matches.reversed() {
            let payload = nsText.substring(with: match.range(at: 1))
            cleaned = (cleaned as NSString).replacingCharacters(in: match.range, with: "")
            let parts = payload.split(separator: "|", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard parts.count == 2, let date = parseWhen(parts[0]) else { continue }
            blocks.insert((text: parts[1], fireDate: date), at: 0)
        }
        return (cleaned.trimmingCharacters(in: .whitespacesAndNewlines), blocks)
    }

    private static func parseWhen(_ raw: String) -> Date? {
        let full = DateFormatter()
        full.locale = Locale(identifier: "zh_CN")
        full.dateFormat = "yyyy-MM-dd HH:mm"
        if let date = full.date(from: raw) { return date }
        let timeOnly = DateFormatter()
        timeOnly.locale = Locale(identifier: "zh_CN")
        timeOnly.dateFormat = "HH:mm"
        guard let time = timeOnly.date(from: raw) else { return nil }
        let calendar = Calendar.current
        let hm = calendar.dateComponents([.hour, .minute], from: time)
        var candidate = calendar.date(bySettingHour: hm.hour ?? 9,
                                      minute: hm.minute ?? 0, second: 0, of: Date())
        if let c = candidate, c <= Date() {
            candidate = calendar.date(byAdding: .day, value: 1, to: c)
        }
        return candidate
    }
}
