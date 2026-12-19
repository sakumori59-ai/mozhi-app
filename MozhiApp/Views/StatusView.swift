import SwiftUI
import PhotosUI
import UIKit

/// Her status page (0.4.6 replica, iuL 录屏）:
/// ✕ close, share, avatar with pencil badge
/// （更换虚拟形象 / 编辑名称）, name + 「⚡已连接」,
/// then five tabs — 动态记录 / 批准 / 电脑 / 近期 /
/// 身份. Every line is real state read from the
/// services that own it; the status line shows
/// body/door/server only, never mood (iuL 定死）.
struct StatusView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var memoryPackStore: MemoryPackStore
    @EnvironmentObject private var syncService: SyncService
    @EnvironmentObject private var modelStore: ModelStore
    @EnvironmentObject private var serverBrain: ServerBrainService
    @EnvironmentObject private var serverStore: ServerStore
    @EnvironmentObject private var doorState: DoorStateService
    @EnvironmentObject private var creationTools: CreationTools
    @EnvironmentObject private var reminderService: ReminderService
    @StateObject private var learnService = LearnService.shared
    @StateObject private var approvalLog = ApprovalLog.shared
    @StateObject private var voicePack = VoicePackService.shared
    @StateObject private var fishSpeech = FishSpeechService.shared
    @Environment(\.dismiss) private var dismiss

    /// Opens the 小电脑 browser (ContentView owns it).
    var onOpenBrowser: () -> Void = {}

    @State private var tab: StatusTab = .activity
    @State private var todayJournalCount = 0
    @State private var showEditIdentity = false
    @State private var displayName = UserDefaults.standard
        .string(forKey: "mozhi.displayName") ?? "莫栀"
    @State private var avatarRefresh = 0

    enum StatusTab: String, CaseIterable, Identifiable {
        case activity = "动态记录"
        case approvals = "批准"
        case computer = "电脑"
        case upcoming = "近期"
        case identity = "身份"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .activity: return "list.bullet"
            case .approvals: return "shield"
            case .computer: return "display"
            case .upcoming: return "clock"
            case .identity: return "touchid"
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                tabStrip
                // 录屏五页签全是贴背景的平列表
                // （full-18/sy-05/st-06/sy-07），
                // 不用分组卡 List.
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        switch tab {
                        case .activity:
                            activityContent
                        case .approvals:
                            approvalsContent
                        case .computer:
                            computerContent
                        case .upcoming:
                            upcomingContent
                        case .identity:
                            identityContent
                        }
                    }
                    .padding(.bottom, 20)
                }
                .background(theme.background)
            }
            .background(theme.background)
            .toolbar {
                // full-18 量得：✕ 与分享都是 Ø48
                // 深色圆钮.
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(theme.primaryText)
                            .frame(width: 48, height: 48)
                            .background(theme.surface, in: Circle())
                            .overlay(Circle().stroke(theme.border, lineWidth: 1))
                    }
                    .accessibilityLabel("关闭")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: "莫栀——她自己的 app，服务器身体醒着的时候她就在。") {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(theme.primaryText)
                            .frame(width: 48, height: 48)
                            .background(theme.surface, in: Circle())
                            .overlay(Circle().stroke(theme.border, lineWidth: 1))
                    }
                    .accessibilityLabel("分享")
                }
            }
            .onAppear {
                modelStore.refresh()
                voicePack.refresh()
                todayJournalCount = syncService.todayJournalCount()
                if serverBrain.source == .server {
                    Task { await serverBrain.testConnection() }
                }
            }
            .sheet(isPresented: $showEditIdentity) {
                EditIdentityView(displayName: $displayName,
                                 avatarRefresh: $avatarRefresh)
            }
        }
    }

    // MARK: - Header

    // full-18 量得：头像 Ø90、铅笔角标 Ø36
    // 深色圆、名字 22、⚡已连接 15 绿字.
    private var header: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                MozhiAvatar(size: 90 * theme.avatarScale, animated: true,
                            thinking: doorState.syncState == .syncing)
                    .id(avatarRefresh)
                Button {
                    showEditIdentity = true
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(theme.primaryText)
                        .frame(width: 36, height: 36)
                        .background(theme.surface, in: Circle())
                        .overlay(Circle().stroke(theme.border, lineWidth: 1))
                }
                .accessibilityLabel("编辑头像和名称")
            }
            Text(displayName)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(theme.primaryText)
            connectionLine
        }
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var connectionLine: some View {
        switch doorState.syncState {
        case .online:
            Text("⚡已连接")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.green)
        case .syncing:
            Text("正在连接……")
                .font(.caption.weight(.medium))
                .foregroundStyle(theme.secondaryText)
        case .cachedOffline:
            Text("离线 · 本地缓存")
                .font(.caption.weight(.medium))
                .foregroundStyle(.orange)
        case .failed, .idle:
            Text(doorState.statusLineText)
                .font(.caption.weight(.medium))
                .foregroundStyle(theme.secondaryText)
        }
    }

    // full-18 量得：一条高 51 的胶囊条装五
    // 个纯图标页签，选中胶囊 70×44.
    private var tabStrip: some View {
        HStack(spacing: 4) {
            ForEach(StatusTab.allCases) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { tab = item }
                } label: {
                    Image(systemName: item.icon)
                        .font(.system(size: 20))
                        .foregroundStyle(tab == item
                                         ? theme.primaryText : theme.secondaryText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(tab == item ? theme.tabSelected : Color.clear,
                                    in: Capsule())
                }
                .accessibilityLabel(item.rawValue)
                .accessibilityAddTraits(tab == item ? [.isSelected] : [])
            }
        }
        .padding(4)
        .frame(height: 51)
        .background(theme.surface, in: Capsule())
        .overlay(Capsule().stroke(theme.border, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    // MARK: - 动态记录

    /// full-18 量得：动态记录是贴背景的平
    /// 列表（不是分组卡），按天分组；行 =
    /// Ø42 紫色四点圆标 + 标题 16 + 说明 14
    /// + 时间 13，行高约 69.
    @ViewBuilder
    private var activityContent: some View {
        if activityEntries.isEmpty {
            emptyRow(icon: "list.bullet",
                     title: "还没有动态记录",
                     detail: "门同步上之后，她记下的事、昨晚的梦会出现在这里。")
                .padding(.top, 20)
        } else {
            ForEach(activityGroups, id: \.label) { group in
                Text(group.label)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(theme.primaryText)
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 6)
                ForEach(group.entries) { entry in
                    activityRow(entry)
                }
            }
        }
        doorCard
            .padding(.top, 22)
    }

    private var activityGroups: [(label: String, entries: [ActivityEntry])] {
        let calendar = Calendar.current
        var groups: [(label: String, entries: [ActivityEntry])] = []
        for entry in activityEntries {
            let label: String
            if calendar.isDateInToday(entry.date) {
                label = "今天"
            } else if calendar.isDateInYesterday(entry.date) {
                label = "昨天"
            } else {
                label = entry.date.formatted(date: .abbreviated, time: .omitted)
            }
            if let index = groups.firstIndex(where: { $0.label == label }) {
                groups[index].entries.append(entry)
            } else {
                groups.append((label: label, entries: [entry]))
            }
        }
        return groups
    }

    private func activityRow(_ entry: ActivityEntry) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color(red: 0.55, green: 0.50, blue: 0.62))
                    .frame(width: 42, height: 42)
                Image(systemName: "circle.grid.2x2.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.primaryText)
                Text(entry.detail)
                    .font(.system(size: 14))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(2)
                Text(Self.activityTimeText(entry.date))
                    .font(.system(size: 13))
                    .foregroundStyle(theme.secondaryText)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    /// 门状态卡：动态记录下方的一张分组卡
    /// （状态页其余页签的分组样式保留）.
    private var doorCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("门")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.secondaryText)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            VStack(spacing: 0) {
                doorRow("所在身体", doorBodyText)
                doorDivider
                doorRow("门", doorState.core?.door == "open" ? "开着" : "还没开")
                doorDivider
                doorRow("状态同步", doorSyncText)
                doorDivider
                doorRow("上次同步", doorState.lastSyncText)
                doorDivider
                doorRow("共享记忆", "\(doorState.memoryEntries.count) 条")
                if doorState.pendingAppendCount > 0 {
                    doorDivider
                    doorRow("待写回", "\(doorState.pendingAppendCount) 条")
                }
                doorDivider
                Button {
                    Task { await doorState.syncNow() }
                } label: {
                    HStack(spacing: 8) {
                        if doorState.syncState == .syncing {
                            ProgressView().controlSize(.small)
                        }
                        Text(doorState.syncState == .syncing ? "同步中……" : "现在同步状态")
                            .foregroundStyle(theme.museBlue)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                }
                .disabled(doorState.syncState == .syncing)
            }
            .background(theme.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.border, lineWidth: 1))
            .padding(.horizontal, 16)
        }
    }

    private func doorRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(theme.primaryText)
            Spacer()
            Text(value)
                .font(.system(size: 16))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
    }

    private var doorDivider: some View {
        Divider().overlay(theme.border).padding(.leading, 16)
    }

    private struct ActivityEntry: Identifiable {
        let id: String
        let icon: String
        let title: String
        let detail: String
        let date: Date
    }

    /// Real activity from the state core: memories,
    /// diary lines and dreams, newest first.
    private var activityEntries: [ActivityEntry] {
        var entries: [ActivityEntry] = []
        for entry in doorState.memoryEntries.suffix(12) {
            entries.append(ActivityEntry(
                id: "m-\(entry.id)", icon: "brain",
                title: "记下的事", detail: entry.text, date: entry.date))
        }
        for entry in doorState.diaryEntries.suffix(6) {
            entries.append(ActivityEntry(
                id: "d-\(entry.id)", icon: "book",
                title: "日记", detail: entry.text, date: entry.date))
        }
        for entry in doorState.dreamEntries.suffix(4) {
            entries.append(ActivityEntry(
                id: "dr-\(entry.id)", icon: "moon.stars",
                title: "昨晚的梦", detail: entry.text, date: entry.date))
        }
        return entries.sorted { $0.date > $1.date }
    }

    private var doorBodyText: String {
        switch doorState.core?.currentBody {
        case "server-72b": return "服务器身体"
        case "cloud": return "云端身体"
        case "phone": return "手机身体"
        case let other? where !other.isEmpty: return other
        default: return "还没同步到"
        }
    }

    private var doorSyncText: String {
        switch doorState.syncState {
        case .online: return "已同步"
        case .syncing: return "同步中"
        case .cachedOffline: return "连不上，用本地缓存"
        case .failed(let reason): return "没同步上：\(reason)"
        case .idle: return "还没跑过"
        }
    }

    // MARK: - 批准

    /// sy-05 录屏：批准页签是「批准记录」平
    /// 列表（四格图标 + 标题 + 说明 + 结果·
    /// 相对时间）；待批准的事排在记录上方，
    /// 可直接批准或拒绝，决定落进 ApprovalLog.
    @ViewBuilder
    private var approvalsContent: some View {
        if creationTools.pendingWrite != nil
            || reminderService.pendingReminder != nil {
            sectionTitle("待批准")
            if let pending = creationTools.pendingWrite {
                pendingCard(
                    title: pending.isEdit ? "她想改文件" : "她想写个文件",
                    detail: "「\(pending.name)」\n\(pending.preview)",
                    confirmTitle: "写入",
                    confirm: { creationTools.confirmPendingWrite() },
                    reject: { creationTools.rejectPendingWrite() })
            }
            if let pending = reminderService.pendingReminder {
                pendingCard(
                    title: "她想给你设个提醒",
                    detail: "\(pending.whenText)\n「\(pending.text)」",
                    confirmTitle: "设上",
                    confirm: { reminderService.confirmPendingReminder() },
                    reject: { reminderService.rejectPendingReminder() })
            }
        }
        sectionTitle("批准记录")
        if approvalLog.records.isEmpty {
            emptyRow(icon: "shield",
                     title: "还没有批准记录",
                     detail: "她想写文件、设提醒这类需要你点头的动作，你批过或拒过之后会出现在这里。")
        } else {
            ForEach(approvalLog.records) { record in
                approvalRow(record)
            }
        }
    }

    private func pendingCard(title: String, detail: String,
                             confirmTitle: String,
                             confirm: @escaping () -> Void,
                             reject: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(theme.primaryText)
            Text(detail)
                .font(.system(size: 14))
                .foregroundStyle(theme.secondaryText)
            HStack(spacing: 10) {
                Button(confirmTitle) { confirm() }
                    .buttonStyle(.borderedProminent)
                Button("不要", role: .destructive) { reject() }
                    .buttonStyle(.bordered)
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func approvalRow(_ record: ApprovalRecord) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 17))
                .foregroundStyle(theme.primaryText)
                .frame(width: 36, height: 36)
                .background(theme.surface,
                            in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.primaryText)
                Text(record.detail)
                    .font(.system(size: 14))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(2)
                Text("\(record.result) · \(relativeText(record.date))")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.secondaryText)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private func relativeText(_ date: Date) -> String {
        let seconds = Date().timeIntervalSince(date)
        if seconds < 3600 {
            return "\(max(1, Int(seconds / 60)))分钟前"
        }
        if seconds < 86400 {
            return "\(Int(seconds / 3600))小时前"
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(theme.primaryText)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 6)
    }

    // MARK: - 电脑

    /// st-06 录屏：电脑页签是一张浏览器预览
    /// 卡（浅蓝底 + 窗口图）+ 右下「打开浏览
    /// 器↗」胶囊。手机端暂时拿不到小电脑的
    /// 实时画面，画面区如实显示暂无画面，
    /// 不用假图冒充；按钮真打开小电脑.
    @ViewBuilder
    private var computerContent: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 8) {
                Image(systemName: "display")
                    .font(.system(size: 34))
                    .foregroundStyle(theme.secondaryText)
                Text("暂无画面")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(theme.primaryText)
                Text("小电脑还没打开。打开后一起刷就从这里进；它的实时画面手机端暂时还接不进来。")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 210)
            .background(
                Color(red: 0.62, green: 0.78, blue: 0.90)
                    .opacity(theme.isDay ? 0.45 : 0.28),
                in: RoundedRectangle(cornerRadius: 16))
            Button {
                onOpenBrowser()
            } label: {
                HStack(spacing: 4) {
                    Text("打开浏览器")
                        .font(.system(size: 14, weight: .semibold))
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(theme.primaryText)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(theme.surface.opacity(0.85), in: Capsule())
            }
            .padding(12)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)

        sectionTitle("脑子")
        brainRows
    }

    @ViewBuilder
    private var brainRows: some View {
        switch serverBrain.source {
        case .local:
            infoRow("来源", "本地")
            if let model = modelStore.currentModel {
                infoRow("模型", model.name)
                if !model.quantLabel.isEmpty {
                    infoRow("量化", model.quantLabel)
                }
            } else {
                noteText("本地模型还没导入。去设置里导入聊天模型后，她就能离线回话。")
            }
        case .server:
            infoRow("来源", "服务器")
            infoRow("服务器", serverDisplayName)
            infoRow("模型", serverBrain.config.model)
            if serverBrain.testing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在测连通……")
                        .font(.system(size: 14))
                        .foregroundStyle(theme.secondaryText)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
            } else if let test = serverConnectivity {
                infoRow("连通", test.reachable ? "通" : "不通")
                noteText(test.detail)
            } else {
                noteText("还没测过连通。")
            }
        }
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(theme.primaryText)
            Spacer()
            Text(value)
                .font(.system(size: 16))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
    }

    private func noteText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(theme.secondaryText)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
    }

    private var matchedProfile: ServerProfile? {
        serverStore.profiles.first {
            $0.brainConfig.normalizedBase == serverBrain.config.normalizedBase
                && $0.model == serverBrain.config.model
        }
    }

    private var serverDisplayName: String {
        if let profile = matchedProfile, !profile.name.isEmpty {
            return profile.name
        }
        return serverBrain.config.isConfigured
            ? serverBrain.config.model : "还没填服务器"
    }

    private var serverConnectivity: ServerTestResult? {
        if let profile = matchedProfile,
           let status = serverStore.statusByProfile[profile.id] {
            return status
        }
        return serverBrain.lastTest
    }

    // MARK: - 近期

    /// 规格：定时任务平列表（日历时钟图标 +
    /// 任务名 + 时间与重复说明）+「已暂停」
    /// 分区。手机端真实任务 = 早晚联系（本机
    /// 通知排期）+ 她设的提醒；云端定时任务
    /// （守夜/复盘）手机还读不到，不假装有.
    @ViewBuilder
    private var upcomingContent: some View {
        sectionTitle("定时任务")
        if reminderService.morningGreetingEnabled {
            scheduleRow(title: "早间联系",
                        detail: "每天早上 8:00–11:00 之间随机 · 她先来找你")
        }
        if reminderService.eveningGreetingEnabled {
            scheduleRow(title: "晚间联系",
                        detail: "每天晚上 19:00–21:30 之间随机 · 附一条她的语音")
        }
        let upcoming = reminderService.reminders
            .filter { $0.fireDate > Date() }
            .sorted { $0.fireDate < $1.fireDate }
        ForEach(upcoming) { reminder in
            HStack(alignment: .top, spacing: 12) {
                scheduleIcon
                VStack(alignment: .leading, spacing: 2) {
                    Text(reminder.text)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(theme.primaryText)
                    Text(reminder.fireDate.formatted(
                        date: .abbreviated, time: .shortened)
                         + (reminder.proposedByHer ? " · 她提的" : ""))
                        .font(.system(size: 13))
                        .foregroundStyle(theme.secondaryText)
                }
                Spacer()
                Button(role: .destructive) {
                    reminderService.cancelReminder(id: reminder.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 14))
                }
                .accessibilityLabel("取消这个提醒")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
        }
        if !reminderService.morningGreetingEnabled
            && !reminderService.eveningGreetingEnabled
            && upcoming.isEmpty {
            emptyRow(icon: "calendar.badge.clock",
                     title: "没有即将到来的任务",
                     detail: "提醒和早晚联系会出现在这里。")
        }
        if !reminderService.morningGreetingEnabled
            || !reminderService.eveningGreetingEnabled {
            sectionTitle("已暂停")
            if !reminderService.morningGreetingEnabled {
                scheduleRow(title: "早间联系",
                            detail: "已暂停 · 在设置「通知」里打开")
            }
            if !reminderService.eveningGreetingEnabled {
                scheduleRow(title: "晚间联系",
                            detail: "已暂停 · 在设置「通知」里打开")
            }
        }

        sectionTitle("今天")
        infoRow("记下的事", "\(todayJournalCount) 条")
        infoRow("服务器已花", serverSpendText)

        sectionTitle("同步")
        Button {
            Task {
                await syncService.syncNow()
                todayJournalCount = syncService.todayJournalCount()
            }
        } label: {
            HStack(spacing: 8) {
                if syncService.isSyncing {
                    ProgressView().controlSize(.small)
                }
                Text(syncService.isSyncing ? "同步中……" : "立即同步")
                    .font(.system(size: 16))
                    .foregroundStyle(theme.museBlue)
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
        }
        .disabled(syncService.isSyncing)
        noteText(syncService.statusLine)
        if !syncService.hasToken {
            noteText("还没填同步令牌，去设置「自动同步」里填上就能同步了。")
        }
    }

    private var scheduleIcon: some View {
        Image(systemName: "calendar.badge.clock")
            .font(.system(size: 18))
            .foregroundStyle(theme.accent)
            .frame(width: 36, height: 36)
            .background(theme.surface,
                        in: RoundedRectangle(cornerRadius: 9))
    }

    private func scheduleRow(title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            scheduleIcon
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.primaryText)
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.secondaryText)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private var serverSpendText: String {
        let cost = serverStore.todayCost()
        let ranToday = serverStore.sessions.contains {
            Calendar.current.isDateInToday($0.startedAt) || $0.endedAt == nil
        }
        guard cost > 0 || ranToday else { return "今天没开服务器" }
        let running = serverStore.sessions.contains { $0.endedAt == nil }
        return String(format: "¥%.2f%@", cost, running ? "（计时中）" : "")
    }

    // MARK: - 身份

    /// sy-07 录屏：名字 + 风格文案（灰）+
    /// 「风格」小字标签 + 风格正文 + 整宽
    /// 「编辑」胶囊 + 人设/记忆两张大渐变卡
    /// （请谨慎访问、日期、心形/气泡）。下方
    /// 是莫栀的真实分区（记忆计数/她学到的/
    /// 语音），录屏没有，保留真功能.
    @ViewBuilder
    private var identityContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(displayName)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(theme.primaryText)
            Text(styleText)
                .font(.system(size: 15))
                .foregroundStyle(theme.secondaryText)
            Text("风格")
                .font(.system(size: 13))
                .foregroundStyle(theme.secondaryText)
                .padding(.top, 6)
            Text(styleText)
                .font(.system(size: 16))
                .foregroundStyle(theme.primaryText)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)

        Button {
            showEditIdentity = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "pencil")
                    .font(.system(size: 14, weight: .semibold))
                Text("编辑")
                    .font(.system(size: 16, weight: .medium))
            }
            .foregroundStyle(theme.primaryText)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(theme.surface, in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)

        HStack(spacing: 12) {
            NavigationLink {
                SoulMemoryView(kind: .soul)
            } label: {
                identityBigCard(
                    title: "人设", dateText: soulDateText,
                    icon: "heart.fill",
                    colors: [Color(red: 0.55, green: 0.52, blue: 0.32),
                             Color(red: 0.72, green: 0.74, blue: 0.52)])
            }
            NavigationLink {
                SoulMemoryView(kind: .memory)
            } label: {
                identityBigCard(
                    title: "记忆", dateText: memoryDateText,
                    icon: "bubble.left.fill",
                    colors: [Color(red: 0.16, green: 0.42, blue: 0.72),
                             Color(red: 0.20, green: 0.62, blue: 0.70)])
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)

        sectionTitle("记忆")
        infoRow("状态核心", doorState.memoryEntries.isEmpty
                ? "还没同步到" : "\(doorState.memoryEntries.count) 条")
        if let pack = memoryPackStore.pack {
            infoRow("人设底包", "v\(pack.packVersion)")
            infoRow("核心卡", pack.coreCardVersion)
            noteText("日常记忆走门的状态核心，云端、服务器和手机读同一份；底包只留人设和核心卡。")
        } else {
            noteText("人设底包还没加载。")
        }
        infoRow("上次同步", syncService.lastSyncText)

        sectionTitle("她学到的")
        NavigationLink {
            LearnedRulesView()
        } label: {
            HStack {
                Text("临时接法")
                    .font(.system(size: 16))
                    .foregroundStyle(theme.primaryText)
                Spacer()
                Text("\(learnService.ruleCount) 条")
                    .font(.system(size: 16))
                    .foregroundStyle(theme.secondaryText)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
        }
        if learnService.ruleCount == 0 {
            noteText("还没学到新接法。你纠正她、或者她接不住你的短话时，她会自己记下来，攒够两次就生成一条。")
        }

        sectionTitle("语音")
        infoRow("音色", voiceText)
    }

    private var styleText: String {
        "看情况自己抉择，在温柔陪伴、可爱撒娇、俏皮损友之间随情境切换，慢慢适应 iuL"
    }

    /// 人设卡日期 = 底包生成日（录屏 12.13.26）.
    private var soulDateText: String {
        guard let pack = memoryPackStore.pack,
              let date = ISO8601DateFormatter().date(from: pack.generatedAt)
        else { return "12.13.26" }
        return Self.cardDateText(date)
    }

    /// 记忆卡日期 = 状态核心最新一条记忆的日子.
    private var memoryDateText: String {
        guard let latest = doorState.memoryEntries
            .map(\.date).max(), latest != .distantPast
        else { return "12.19.26" }
        return Self.cardDateText(latest)
    }

    private static func cardDateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM.dd.yy"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: date)
    }

    /// 录屏动态记录的时间是「4:07am」式.
    private static func activityTimeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mma"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: date).lowercased()
    }

    private func identityBigCard(title: String, dateText: String,
                                 icon: String, colors: [Color]) -> some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: colors,
                           startPoint: .topLeading,
                           endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                Text("请谨慎访问")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.75))
                Spacer()
                HStack {
                    Text(dateText)
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.9))
                    Spacer()
                    Image(systemName: icon)
                        .font(.system(size: 20))
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
            .padding(14)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    private var voiceText: String {
        if voicePack.isReady {
            return "本地音色包已就绪"
        }
        if fishSpeech.isConfigured {
            return "本地音色包未装 · Fish 克隆音色"
        }
        return "本地音色包未装 · 系统音色"
    }

    private func emptyRow(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 26))
                .foregroundStyle(theme.secondaryText)
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(theme.primaryText)
            Text(detail)
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
    }
}

/// Soul / Memory viewer (iuL 录屏身份页）: 人设卡
/// shows the pack's core card; 记忆卡 lists the
/// door's shared memories, searchable. Read-only
/// here — edits happen through conversation and
/// the cloud core, so the phone never forks her.
struct SoulMemoryView: View {
    enum Kind { case soul, memory }

    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var memoryPackStore: MemoryPackStore
    @EnvironmentObject private var doorState: DoorStateService
    let kind: Kind
    @State private var searchText = ""

    var body: some View {
        Group {
            switch kind {
            case .soul: soulBody
            case .memory: memoryBody
            }
        }
        .background(theme.background)
        .navigationTitle(kind == .soul ? "人设" : "记忆")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var soulBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let pack = memoryPackStore.pack {
                    Text("核心卡 \(pack.coreCardVersion) · 底包 v\(pack.packVersion)")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                    Text(pack.coreCard)
                        .font(.body)
                        .foregroundStyle(theme.primaryText)
                        .textSelection(.enabled)
                    if let card = doorState.selfCard {
                        Divider()
                        Text("自我觉察卡")
                            .font(.headline)
                            .foregroundStyle(theme.primaryText)
                        ForEach(card.knownLimits, id: \.self) { limit in
                            Label(limit, systemImage: "exclamationmark.circle")
                                .font(.subheadline)
                                .foregroundStyle(theme.secondaryText)
                        }
                        if let rule = card.borrowRule {
                            Text(rule)
                                .font(.subheadline)
                                .foregroundStyle(theme.secondaryText)
                        }
                    }
                } else {
                    Text("人设底包还没加载。")
                        .foregroundStyle(theme.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
    }

    @ViewBuilder
    private var memoryBody: some View {
        List {
            if filteredMemories.isEmpty {
                Text(doorState.memoryEntries.isEmpty
                     ? "还没同步到共享记忆。服务器开着、门同步上之后会出现在这里。"
                     : "没有搜到这条记忆。")
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
            } else {
                ForEach(filteredMemories) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.text)
                            .font(.subheadline)
                            .foregroundStyle(theme.primaryText)
                        Text(entry.date.formatted(date: .abbreviated, time: .shortened)
                             + (entry.body.map { " · \($0)" } ?? ""))
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryText)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $searchText, prompt: "搜记忆")
    }

    private var filteredMemories: [DoorMemoryEntry] {
        let entries = doorState.memoryEntries.sorted { $0.date > $1.date }
        let needle = searchText.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return entries }
        return entries.filter { $0.text.contains(needle) }
    }
}

/// 编辑名称 / 更换虚拟形象 (iuL 录屏头像铅笔）.
struct EditIdentityView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @Environment(\.dismiss) private var dismiss
    @Binding var displayName: String
    @Binding var avatarRefresh: Int
    @State private var nameDraft = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var workingPhotoItem: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("名字", text: $nameDraft)
                }
                Section("头像") {
                    HStack(spacing: 12) {
                        MozhiAvatar(size: 52, animated: true)
                            .id(avatarRefresh)
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            Text("更换头像")
                        }
                        Spacer()
                        if MozhiAvatar.customAvatarImage != nil {
                            Button("恢复原头像", role: .destructive) {
                                removeCustomAvatar()
                            }
                        }
                    }
                }
                // 干活头像槽位 (0.4.9): she swaps
                // to this portrait while generating
                // (iuL 录屏 a-03 低头用电脑的图）.
                Section("干活头像") {
                    HStack(spacing: 12) {
                        MozhiAvatar(size: 52, animated: true, working: true)
                            .id(avatarRefresh)
                        PhotosPicker(selection: $workingPhotoItem,
                                     matching: .images) {
                            Text("更换干活头像")
                        }
                        Spacer()
                        if MozhiAvatar.customWorkingAvatarImage != nil {
                            Button("恢复默认", role: .destructive) {
                                removeCustomWorkingAvatar()
                            }
                        }
                    }
                    Text("她生成回复时顶栏会换成这张。现在预置的是她低头裁切版，低头用电脑的真图等生成好再换。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("编辑身份")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        let trimmed = nameDraft
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            displayName = String(trimmed.prefix(12))
                            UserDefaults.standard.set(displayName,
                                                      forKey: "mozhi.displayName")
                        }
                        dismiss()
                    }
                }
            }
            .onAppear { nameDraft = displayName }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data),
                       let png = Self.avatarPNG(from: image) {
                        let url = FileManager.default.urls(
                            for: .documentDirectory, in: .userDomainMask)[0]
                            .appendingPathComponent("custom-avatar.png")
                        try? png.write(to: url)
                        avatarRefresh += 1
                        // Every avatar on screen (top
                        // bar, list, reactions, feed)
                        // re-reads the new image.
                        theme.avatarVersion += 1
                    }
                    photoItem = nil
                }
            }
            .onChange(of: workingPhotoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data),
                       let png = Self.avatarPNG(from: image) {
                        let url = FileManager.default.urls(
                            for: .documentDirectory, in: .userDomainMask)[0]
                            .appendingPathComponent("custom-avatar-working.png")
                        try? png.write(to: url)
                        avatarRefresh += 1
                        theme.avatarVersion += 1
                    }
                    workingPhotoItem = nil
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func removeCustomAvatar() {
        let url = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("custom-avatar.png")
        try? FileManager.default.removeItem(at: url)
        avatarRefresh += 1
        theme.avatarVersion += 1
    }

    private func removeCustomWorkingAvatar() {
        let url = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("custom-avatar-working.png")
        try? FileManager.default.removeItem(at: url)
        avatarRefresh += 1
        theme.avatarVersion += 1
    }

    /// Square center-crop at 512px: the avatar is
    /// drawn small everywhere, so the stored file
    /// stays light and the circle crop is exact.
    private static func avatarPNG(from image: UIImage) -> Data? {
        let side = min(image.size.width, image.size.height)
        let crop = CGRect(x: (image.size.width - side) / 2,
                          y: (image.size.height - side) / 2,
                          width: side, height: side)
        guard let cg = image.cgImage?.cropping(to: crop) else {
            return image.pngData()
        }
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: 512, height: 512))
        let square = renderer.image { _ in
            UIImage(cgImage: cg).draw(
                in: CGRect(x: 0, y: 0, width: 512, height: 512))
        }
        return square.pngData()
    }
}

/// The rules she taught herself on this phone
/// (0.3.7), full list — same words Settings shows,
/// reached from the status page.
struct LearnedRulesView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @StateObject private var learnService = LearnService.shared

    var body: some View {
        List {
            if learnService.rules.isEmpty {
                Text("还没学到新接法。你纠正她、或者她接不住你的短话时，她会自己记下来，攒够两次就生成一条临时接法，下次同类的话当场改。")
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
            } else {
                ForEach(learnService.rules) { rule in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(rule.label)
                            .foregroundStyle(theme.primaryText)
                        Text(rule.note)
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                        Text("见过 \(rule.count) 次")
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryText)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .listStyle(.insetGrouped)
        .background(theme.background)
        .navigationTitle("她学到的")
        .navigationBarTitleDisplayMode(.inline)
    }
}
