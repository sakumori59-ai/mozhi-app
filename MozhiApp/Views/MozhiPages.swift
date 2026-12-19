import SwiftUI

// MARK: - 炒币持仓（只读）

/// Crypto positions, read-only mirror (0.4.6
/// 「莫栀的」): the cloud hook owns watching and
/// orders; this page shows the last confirmed
/// snapshot with its date, plainly labeled —
/// live prices are not faked on the phone.
struct CryptoPositionsView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("手机只读展示。盯盘和下单在云端走既定规则，动作需要你授权时云端会叫你。",
                          systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                }
                Section("持仓（2026-12-19 确认快照）") {
                    positionRow(
                        symbol: "ETH", qty: "0.005123",
                        entry: "1,442.67", stop: "1,442.67（已移保本）",
                        plan: "+10%（1,586.94）卖一半，余仓回落 5% 卖")
                    positionRow(
                        symbol: "BTC", qty: "0.00012781",
                        entry: "46,896.4", stop: "44,516",
                        plan: "1R（49,276.8）移保本，+10%（51,586.04）卖一半")
                }
                Section("账户") {
                    LabeledContent("现金", value: "1.57 USDT")
                    LabeledContent("权益（快照时）", value: "约 15.57 USDT")
                    LabeledContent("本金", value: "¥100（14.97 USDT）")
                    Text("规则：只做 BTC/ETH 现货，趋势过滤 + 15 分钟确认进场，单笔风险 2%，连亏 3 笔停一天，权益 ≤10.48 USDT 停手。")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                }
            }
            .listStyle(.insetGrouped)
            .background(theme.background)
            .navigationTitle("炒币")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func positionRow(symbol: String, qty: String,
                             entry: String, stop: String,
                             plan: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(symbol)
                    .font(.headline)
                    .foregroundStyle(theme.primaryText)
                Spacer()
                Text(qty)
                    .font(.subheadline.monospaced())
                    .foregroundStyle(theme.secondaryText)
            }
            LabeledContent("买入价", value: entry)
                .font(.subheadline)
            LabeledContent("止损", value: stop)
                .font(.subheadline)
            Text(plan)
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 耳朵

/// Ears entry (0.4.6 「莫栀的」): she listens to
/// co-watched videos and songs — never to iuL
/// himself (2026-12-19 定）. Sending a clip lands
/// in chat as a file she can hear on the server.
struct EarsView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @Environment(\.dismiss) private var dismiss
    var onDiscuss: (String) -> Void = { _ in }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: "ear")
                                .font(.system(size: 24))
                                .foregroundStyle(theme.accent)
                            Text("她的耳朵")
                                .font(.headline)
                                .foregroundStyle(theme.primaryText)
                        }
                        Text("耳朵只听一起看的视频和歌，不听你本人说话。服务器上的耳朵是 faster-whisper，能转写也能听音调情绪。")
                            .font(.subheadline)
                            .foregroundStyle(theme.secondaryText)
                    }
                    .padding(.vertical, 4)
                }
                Section("给她听") {
                    Button {
                        onDiscuss("我发个视频给你听，你听听讲了什么。")
                    } label: {
                        Label("发视频给她听", systemImage: "video")
                    }
                    Button {
                        onDiscuss("我发首歌给你听，你听听氛围。")
                    } label: {
                        Label("发歌给她听", systemImage: "music.note")
                    }
                    Button {
                        onDiscuss("一起刷的时候你听视频的声音，听到什么告诉我。")
                    } label: {
                        Label("一起刷时开耳朵", systemImage: "safari")
                    }
                }
                Section("听感口径") {
                    Text("说话声大体听得清，一起刷时可报原句；个别词靠字幕校正会标明。音乐只说氛围，不装听清。")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                }
            }
            .listStyle(.insetGrouped)
            .background(theme.background)
            .navigationTitle("耳朵")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 梦和日记

/// Dreams & diary (0.4.6 「莫栀的」): last night's
/// dream and recent diary lines from the door's
/// state core, with honest empty states before
/// the first sync.
struct DreamsDiaryView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var doorState: DoorStateService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("昨晚的梦") {
                    if let dream = doorState.dreamEntries
                        .max(by: { $0.date < $1.date }) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(dream.text)
                                .font(.body)
                                .foregroundStyle(theme.primaryText)
                            Text(dream.date.formatted(
                                date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(theme.secondaryText)
                        }
                        .padding(.vertical, 4)
                    } else {
                        emptyText("还没同步到昨晚的梦。门同步上之后，她的梦会出现在这里。")
                    }
                }
                Section("日记") {
                    if doorState.diaryEntries.isEmpty {
                        emptyText("日记还没同步过来。她每晚 23:30 写日记，同步后能在这里看。")
                    } else {
                        ForEach(doorState.diaryEntries
                            .sorted { $0.date > $1.date }) { entry in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.text)
                                    .font(.subheadline)
                                    .foregroundStyle(theme.primaryText)
                                Text(entry.date.formatted(
                                    date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(theme.secondaryText)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                Section("更早的梦") {
                    let older = doorState.dreamEntries
                        .sorted { $0.date > $1.date }
                        .dropFirst()
                    if older.isEmpty {
                        emptyText("没有更早的梦了。")
                    } else {
                        ForEach(Array(older)) { entry in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.text)
                                    .font(.subheadline)
                                    .foregroundStyle(theme.primaryText)
                                Text(entry.date.formatted(
                                    date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(theme.secondaryText)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .background(theme.background)
            .navigationTitle("梦和日记")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func emptyText(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(theme.secondaryText)
    }
}

// MARK: - 本地身体

/// Local body status (0.4.6 「莫栀的」): what the
/// phone side of her can do right now — door
/// sync, memory alignment, local model state.
/// The offline body was cut (2026-12-19); the
/// phone talks to the server body and says so.
struct LocalBodyView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var doorState: DoorStateService
    @EnvironmentObject private var modelStore: ModelStore
    @EnvironmentObject private var serverBrain: ServerBrainService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        MozhiAvatar(size: 44, animated: true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("手机身体")
                                .font(.headline)
                                .foregroundStyle(theme.primaryText)
                            Text(doorState.statusLineText)
                                .font(.caption)
                                .foregroundStyle(theme.secondaryText)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("门与记忆") {
                    LabeledContent("所在身体", value: bodyText)
                    LabeledContent("共享记忆", value: "\(doorState.memoryEntries.count) 条")
                    LabeledContent("上次同步", value: doorState.lastSyncText)
                    if doorState.pendingAppendCount > 0 {
                        LabeledContent("待写回", value: "\(doorState.pendingAppendCount) 条")
                    }
                    Button {
                        Task { await doorState.syncNow() }
                    } label: {
                        HStack(spacing: 8) {
                            if doorState.syncState == .syncing {
                                ProgressView().controlSize(.small)
                            }
                            Text(doorState.syncState == .syncing
                                 ? "同步中……" : "现在同步状态")
                        }
                    }
                    .disabled(doorState.syncState == .syncing)
                }
                Section("聊天身体") {
                    LabeledContent("来源",
                                   value: serverBrain.source == .server
                                       ? "服务器身体" : "本地模型")
                    if serverBrain.source == .server {
                        Text("离线身体已砍：没网或服务器关着时，她不在手机上冒充回复，会明说连不上。")
                            .font(.footnote)
                            .foregroundStyle(theme.secondaryText)
                    }
                    if let model = modelStore.currentModel {
                        LabeledContent("本地模型（备用）", value: model.name)
                    } else {
                        LabeledContent("本地模型（备用）", value: "未导入")
                    }
                }
                Section("电脑身体") {
                    Text("寝室电脑经 MuseLink 接入（全盘读写，exec 关）。电脑身体的状态在云端看，手机这边只报门的状态。")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                }
            }
            .listStyle(.insetGrouped)
            .background(theme.background)
            .navigationTitle("本地身体")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear { modelStore.refresh() }
        }
    }

    private var bodyText: String {
        switch doorState.core?.currentBody {
        case "server-72b": return "服务器身体"
        case "cloud": return "云端身体"
        case "phone": return "手机身体"
        case let other? where !other.isEmpty: return other
        default: return "还没同步到"
        }
    }
}

// MARK: - 已归档

/// Archived threads (0.4.6): reached from the
/// side menu; tap to reopen, swipe to unarchive
/// or delete.
struct ArchivedChatsView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var chatStore: ChatStore
    @Environment(\.dismiss) private var dismiss
    var onOpen: (UUID) -> Void = { _ in }

    private var archived: [Conversation] {
        chatStore.conversations.filter { $0.isArchived }
    }

    var body: some View {
        NavigationStack {
            Group {
                if archived.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "archivebox")
                            .font(.system(size: 28))
                            .foregroundStyle(theme.secondaryText)
                        Text("没有归档的对话")
                            .font(.headline)
                            .foregroundStyle(theme.primaryText)
                        Text("在对话的 ••• 菜单里点「归档」，对话就会收进这里。")
                            .font(.subheadline)
                            .foregroundStyle(theme.secondaryText)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(24)
                } else {
                    List {
                        ForEach(archived) { conversation in
                            Button {
                                onOpen(conversation.id)
                            } label: {
                                HStack(spacing: 12) {
                                    MozhiAvatar(size: 38)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(conversation.title)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(theme.primaryText)
                                            .lineLimit(1)
                                        Text(conversation.lastPreview ?? "还没聊过")
                                            .font(.subheadline)
                                            .foregroundStyle(theme.secondaryText)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                }
                            }
                            .swipeActions(edge: .leading) {
                                Button {
                                    chatStore.setArchived(conversation.id,
                                                          archived: false)
                                } label: {
                                    Label("取消归档", systemImage: "tray.and.arrow.up")
                                }
                                .tint(theme.museBlue)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    chatStore.deleteConversation(conversation.id)
                                } label: {
                                    Label("删掉", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .background(theme.background)
            .navigationTitle("已归档")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
