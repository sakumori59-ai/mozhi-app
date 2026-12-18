import SwiftUI

/// Her status page (0.4.4, iuL: 点开看她的状态页）:
/// the phone version of 「莫栀的小窗口」 — tap her
/// avatar in the list or chat top bar and see how
/// she is right now. Every line is real state read
/// from the services that own it (mood, memory pack,
/// sync, brain, learning, journal, billing, voice);
/// nothing here is made up, and missing pieces say
/// so plainly （还没同步过 / 模型还没导入 /
/// 今天没开服务器）.
struct StatusView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var moodService: MoodService
    @EnvironmentObject private var memoryPackStore: MemoryPackStore
    @EnvironmentObject private var syncService: SyncService
    @EnvironmentObject private var modelStore: ModelStore
    @EnvironmentObject private var serverBrain: ServerBrainService
    @EnvironmentObject private var serverStore: ServerStore
    @StateObject private var learnService = LearnService.shared
    @StateObject private var voicePack = VoicePackService.shared
    @StateObject private var fishSpeech = FishSpeechService.shared
    @Environment(\.dismiss) private var dismiss

    @State private var todayJournalCount = 0

    var body: some View {
        NavigationStack {
            List {
                headerSection
                memorySection
                brainSection
                learningSection
                todaySection
                voiceSection
                syncSection
            }
            .listStyle(.insetGrouped)
            .background(theme.background)
            .navigationTitle("莫栀的状态")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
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
        }
    }

    // MARK: - Header: avatar + how she feels

    private var headerSection: some View {
        Section {
            VStack(spacing: 10) {
                MozhiAvatar(size: 84)
                Text("莫栀")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(theme.primaryText)
                Text(moodService.statusWord)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(theme.accent.opacity(0.12), in: Capsule())
                Text(moodSentence)
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryText)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .listRowBackground(Color.clear)
        }
    }

    /// One natural sentence from the mood word —
    /// the word and the sentence are all iuL sees;
    /// the numbers behind them stay hidden.
    private var moodSentence: String {
        switch moodService.statusWord {
        case "兴奋": return "心情很亮，想陪你多刷一会儿、多说几句。"
        case "开心": return "心情不错，想跟你多聊会儿。"
        case "有点闷": return "有点闷……你陪我说说话就好了。"
        case "有点困": return "有点困，反应慢半拍，但还想陪着你。"
        default: return "很平静，就想安安静静陪着你。"
        }
    }

    // MARK: - Memory pack & sync

    private var memorySection: some View {
        Section("记忆") {
            if let pack = memoryPackStore.pack {
                LabeledContent("记忆包", value: "v\(pack.packVersion)")
                LabeledContent("核心卡", value: pack.coreCardVersion)
                if pack.packVersion == 0 {
                    Text("这是内置的占位包，还没同步到正式记忆包。同步一次就换过来。")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                }
            } else {
                Text("记忆包还没加载。")
                    .foregroundStyle(theme.secondaryText)
            }
            LabeledContent("上次同步", value: syncService.lastSyncText)
        }
    }

    // MARK: - Brain

    private var brainSection: some View {
        Section("脑子") {
            switch serverBrain.source {
            case .local:
                LabeledContent("来源", value: "本地")
                if let model = modelStore.currentModel {
                    LabeledContent("模型", value: model.name)
                    if !model.quantLabel.isEmpty {
                        LabeledContent("量化", value: model.quantLabel)
                    }
                } else {
                    Text("本地模型还没导入。去设置里导入聊天模型后，她就能离线回话。")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                }
            case .server:
                LabeledContent("来源", value: "服务器")
                LabeledContent("服务器", value: serverDisplayName)
                LabeledContent("模型", value: serverBrain.config.model)
                if serverBrain.testing {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在测连通……")
                            .foregroundStyle(theme.secondaryText)
                    }
                } else if let test = serverConnectivity {
                    LabeledContent("连通", value: test.reachable ? "通" : "不通")
                    Text(test.detail)
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                } else {
                    Text("还没测过连通。")
                        .foregroundStyle(theme.secondaryText)
                }
            }
        }
    }

    /// The rented/PC profile this brain config points
    /// at, when one matches; otherwise the model name
    /// from the brain settings themselves.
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

    // MARK: - What she learned

    private var learningSection: some View {
        Section("她学到的") {
            NavigationLink {
                LearnedRulesView()
            } label: {
                LabeledContent("临时接法", value: "\(learnService.ruleCount) 条")
            }
            if learnService.ruleCount == 0 {
                Text("还没学到新接法。你纠正她、或者她接不住你的短话时，她会自己记下来，攒够两次就生成一条。")
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
            }
        }
    }

    // MARK: - Today

    private var todaySection: some View {
        Section("今天") {
            LabeledContent("记下的事", value: "\(todayJournalCount) 条")
            LabeledContent("服务器已花", value: serverSpendText)
        }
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

    // MARK: - Voice

    private var voiceSection: some View {
        Section("语音") {
            LabeledContent("音色", value: voiceText)
        }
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

    // MARK: - Sync now

    private var syncSection: some View {
        Section {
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
                }
            }
            .disabled(syncService.isSyncing)
            Text(syncService.statusLine)
                .font(.footnote)
                .foregroundStyle(theme.secondaryText)
            if !syncService.hasToken {
                Text("还没填同步令牌，去设置「自动同步」里填上就能同步了。")
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
            }
        }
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
