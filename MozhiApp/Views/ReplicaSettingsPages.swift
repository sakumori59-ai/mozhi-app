import SwiftUI
import WebKit

/// Muse-style settings pages (0.4.7 replica,
/// iuL 录屏 full-08/10/12): 外观 with preview
/// card + theme circles + avatar appearance +
/// 系统/浅色/深色 mode list, and the remaining
/// settings rows. 0.4.8 (iuL 定「没这个功能就
/// 不要装」): every row here does a real thing
/// when tapped — real toggles wired to real
/// services, real data cleared, real pages.
/// Rows whose function does not exist on the
/// phone （钱包绑定、兑现推荐码、闹钟、退出）
/// are gone, not decorated; the wallet page
/// says plainly that payments run through the
/// cloud approval flow.

struct ReplicaSettingsSection: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var chatStore: ChatStore
    @State private var showArchived = false
    @State private var demoNote = false

    var body: some View {
        Section {
            NavigationLink {
                AppearanceView()
            } label: {
                replicaRow("外观", icon: "paintpalette",
                           value: theme.mode.label)
            }
            NavigationLink {
                WalletView()
            } label: {
                replicaRow("钱包", icon: "wallet.pass")
            }
            NavigationLink {
                NotificationsSettingsView()
            } label: {
                replicaRow("通知", icon: "bell")
            }
            NavigationLink {
                BrowserSettingsView()
            } label: {
                replicaRow("浏览器", icon: "safari")
            }
            NavigationLink {
                AppLockSettingsView()
            } label: {
                replicaRow("应用锁", icon: "lock")
            }
            Button {
                chatStore.appendOptionsDemo()
                demoNote = true
            } label: {
                replicaRow("演示选项卡", icon: "checklist",
                           value: demoNote ? "已放进当前对话" : nil)
            }
        } header: {
            Text("莫栀")
        } footer: {
            Text("演示选项卡会在当前对话里放一条带选项的消息，点选后打双勾并作为你的话发出去。")
        }
        Section {
            NavigationLink {
                DataControlsView(showArchived: $showArchived)
            } label: {
                replicaRow("流量控制", icon: "arrow.triangle.2.circlepath")
            }
            NavigationLink {
                HelpSupportView()
            } label: {
                replicaRow("帮助与支持", icon: "questionmark.circle")
            }
            NavigationLink {
                LegalInfoView()
            } label: {
                replicaRow("法律信息", icon: "doc.text")
            }
        }
        Section {
            NavigationLink {
                AccountView()
            } label: {
                replicaRow("你的账户", icon: "person.crop.circle",
                           value: "sakumori59")
            }
            LabeledContent("版本", value: "0.4.8 (30)")
        }
        .sheet(isPresented: $showArchived) {
            ArchivedChatsView(onOpen: { _ in showArchived = false })
        }
    }

    private func replicaRow(_ title: String, icon: String,
                            value: String? = nil) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(theme.accent)
                .frame(width: 26)
            Text(title).foregroundStyle(theme.primaryText)
            Spacer()
            if let value {
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryText)
            }
        }
    }
}

// MARK: - 外观 (full-10)

struct AppearanceView: View {
    @EnvironmentObject private var theme: DayNightTheme

    var body: some View {
        Form {
            Section {
                previewCard
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            Section("聊天主题") {
                themeCircles
            }
            Section("虚拟形象外观") {
                Picker("大小", selection: $theme.avatarSizeLabel) {
                    ForEach(["小", "中", "大"], id: \.self) { Text($0) }
                }
                Picker("背景颜色", selection: $theme.avatarBackgroundLabel) {
                    ForEach(["系统", "白色", "黑色", "栀子绿"], id: \.self) { Text($0) }
                }
            }
            Section("模式") {
                ForEach(DayNightTheme.Mode.allCases, id: \.self) { mode in
                    Button {
                        theme.mode = mode
                    } label: {
                        HStack {
                            Text(mode.label)
                                .foregroundStyle(theme.primaryText)
                            Spacer()
                            if theme.mode == mode {
                                Image(systemName: "checkmark")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.museBlue)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("外观")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Mini chat preview with the blue frame
    /// (iuL 录屏 full-10 预览卡, 0.4.9 量得）:
    /// 198×175 居中、圆角 24、蓝边 2；里面
    /// 的气泡条是缩小的（120/95/135）.
    private var previewCard: some View {
        VStack(spacing: 6) {
            AvatarNameCapsule(name: "莫栀",
                              statusText: "服务器身体 · 门开着")
                .scaleEffect(0.72)
                .frame(height: 74)
            HStack {
                Spacer()
                RoundedRectangle(cornerRadius: 12)
                    .fill(theme.bubble)
                    .frame(width: 120, height: 30)
            }
            HStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(theme.herBubble)
                    .frame(width: 95, height: 22)
                Spacer()
            }
            HStack {
                Spacer()
                RoundedRectangle(cornerRadius: 12)
                    .fill(theme.bubble)
                    .frame(width: 135, height: 18)
            }
        }
        .padding(12)
        .frame(width: 198, height: 175)
        .background(theme.background, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24)
            .stroke(theme.museBlue, lineWidth: 2))
        .frame(maxWidth: .infinity)
    }

    /// Theme circles: her avatar first, then the
    /// color dots (iuL 录屏 full-10).
    private var themeCircles: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Array(DayNightTheme.chatThemeColors.enumerated()),
                        id: \.offset) { index, item in
                    Button {
                        theme.chatThemeIndex = index
                    } label: {
                        ZStack {
                            if index == 0 {
                                MozhiAvatar(size: 38)
                            } else {
                                Circle()
                                    .fill(item.bubble(isDay: theme.isDay))
                                    .frame(width: 38, height: 38)
                            }
                            if theme.chatThemeIndex == index {
                                Circle()
                                    .stroke(theme.museBlue, lineWidth: 2.5)
                                    .frame(width: 44, height: 44)
                            }
                        }
                        .frame(width: 46, height: 46)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.name)
                }
            }
            .padding(.vertical, 4)
        }
    }
}

// MARK: - 钱包

/// Honest wallet page (0.4.8, iuL 定「没这个
/// 功能就不要装」): the phone binds no payment
/// method and pretends at none. Server-body
/// payments run through the cloud approval
/// flow — she quotes the price, iuL approves,
/// the saved card on the service side pays.
struct WalletView: View {
    @EnvironmentObject private var theme: DayNightTheme

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "wallet.pass")
                        .font(.system(size: 30))
                        .foregroundStyle(theme.primaryText)
                        .frame(width: 58, height: 58)
                        .background(theme.surface,
                                    in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14)
                            .stroke(theme.border, lineWidth: 1))
                    Text("钱包")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(theme.primaryText)
                    Text("手机端暂无钱包功能，这里不绑卡、也不存支付方式。")
                        .font(.subheadline)
                        .foregroundStyle(theme.secondaryText)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            Section("付款怎么走") {
                Text("服务器身体的花费（RunPod 开机、充值）在云端走批准流程：她先把价格和时长报给你，你点头才扣。已绑的工行万事达卡在 RunPod 那边管理，手机里不存卡号。")
                    .font(.subheadline)
                    .foregroundStyle(theme.primaryText)
                Text("买东西也一样：她把价格和链接给你看，你批准后才付，没有预先批准的额度。花费明细在侧边菜单「服务器」页能看到今天花了多少。")
                    .font(.subheadline)
                    .foregroundStyle(theme.primaryText)
            }
        }
        .navigationTitle("钱包")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Remaining rows

private struct NotificationsSettingsView: View {
    @EnvironmentObject private var reminderService: ReminderService

    var body: some View {
        Form {
            Section {
                Toggle("早上主动联系",
                       isOn: $reminderService.morningGreetingEnabled)
                Toggle("晚上主动联系",
                       isOn: $reminderService.eveningGreetingEnabled)
            } header: {
                Text("早晚联系")
            } footer: {
                Text("开关直接改她的通知排期：早上在 8–11 点、晚上在 19:00–21:30 之间随机一个时间来找你，关掉就不再排。")
            }
            Section {
                Text(reminderService.statusLine)
                    .font(.subheadline)
                if reminderService.authorization == .notDetermined {
                    Button("允许通知") {
                        Task { await reminderService.requestAuthorization() }
                    }
                }
            } header: {
                Text("系统通知权限")
            } footer: {
                Text("提醒和早晚联系都走系统通知。权限被关时她设的提醒不会响，去 iPhone 设置里给「莫栀」打开通知。")
            }
        }
        .navigationTitle("通知")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reminderService.refreshAuthorization() }
    }
}

private struct BrowserSettingsView: View {
    @State private var cleared = false

    var body: some View {
        Form {
            Section {
                Button("清除云浏览器 Cookie", role: .destructive) {
                    let types = WKWebsiteDataStore.allWebsiteDataTypes()
                    WKWebsiteDataStore.default().removeData(
                        ofTypes: types,
                        modifiedSince: .distantPast) {
                            cleared = true
                        }
                }
                if cleared {
                    Text("清好了。小电脑里的登录状态会重新走一遍。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("清的是小电脑浏览器在这台手机上的 Cookie 和缓存，不影响你在电脑 Chrome 里的登录。")
            }
        }
        .navigationTitle("浏览器")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AppLockSettingsView: View {
    @AppStorage("settings.appLockFaceID") private var faceID = false

    var body: some View {
        Form {
            Section {
                Toggle("打开时要求面容 ID", isOn: $faceID)
            } footer: {
                Text("打开后每次回到 app 都要过面容 ID（或设备密码）。JustForMe 文件夹自带面容锁，不受这个开关影响。")
            }
        }
        .navigationTitle("应用锁")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct DataControlsView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var chatStore: ChatStore
    @Binding var showArchived: Bool
    @AppStorage("settings.helpImprove") private var helpImprove = false
    @State private var confirmReset = false
    @State private var resetDone = false

    var body: some View {
        Form {
            Section {
                Toggle("帮助改进 AI 模型", isOn: $helpImprove)
            } footer: {
                Text("关着就是不参与。你之前定的：不参与消息上传改善软件的计划。")
            }
            Section {
                Button("归档的聊天") { showArchived = true }
                    .foregroundStyle(theme.primaryText)
                LabeledContent("导入记忆", value: "在设置「记忆包」里")
                LabeledContent("下载你的智能体数据",
                               value: "云端 Settings 导出")
            }
            Section {
                Button("重置莫栀", role: .destructive) {
                    confirmReset = true
                }
                if resetDone {
                    Text("手机上的聊天记录清完了。她的记忆在状态核心和云端，没动。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("重置只清这台手机上的聊天记录和选项选择；她的共享记忆、梦和日记在状态核心里，不受影响。删了找不回来，所以会再问你一次。")
            }
        }
        .navigationTitle("流量控制")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("重置莫栀？", isPresented: $confirmReset,
                            titleVisibility: .visible) {
            Button("重置", role: .destructive) {
                for conversation in chatStore.conversations {
                    chatStore.deleteConversation(conversation.id)
                }
                UserDefaults.standard.removeObject(
                    forKey: "chat.optionSelections")
                resetDone = true
            }
            Button("算了", role: .cancel) {}
        } message: {
            Text("这台手机上的全部聊天记录会删掉，找不回来。她的记忆在状态核心里，不动。")
        }
    }
}

struct HelpSupportView: View {
    @AppStorage("settings.shakeToReport") private var shake = true
    @State private var feedback = ""
    @State private var sentNote: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Muse 帮助中心", value: "云端 app 里")
                VStack(alignment: .leading, spacing: 8) {
                    Text("提交反馈")
                        .font(.subheadline.weight(.medium))
                    TextField("写下问题或想法", text: $feedback, axis: .vertical)
                        .lineLimit(3...6)
                    Button("提交") {
                        sentNote = feedback.trimmingCharacters(in: .whitespaces).isEmpty
                            ? "先写点东西。"
                            : "记下了。手机版的反馈先存在本地，下次同步时带给云端的她转交。"
                        if sentNote?.hasPrefix("记下了") == true {
                            var saved = UserDefaults.standard.stringArray(
                                forKey: "settings.localFeedback") ?? []
                            saved.append(feedback)
                            UserDefaults.standard.set(saved,
                                                      forKey: "settings.localFeedback")
                            feedback = ""
                        }
                    }
                    if let sentNote {
                        Text(sentNote).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Toggle("摇晃手机来报告问题", isOn: $shake)
            }
        }
        .navigationTitle("帮助与支持")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LegalInfoView: View {
    var body: some View {
        Form {
            Section("法律信息") {
                Text("莫栀手机版是你自己的侧载 app：聊天数据存在这台手机，服务器身体跑在你自己的 RunPod 账户上，共享记忆的完整副本在云端。")
                    .font(.subheadline)
                Text("Fish Audio、RunPod 等第三方服务按各自条款计费与处理数据；她生成的内容由你使用与保管。")
                    .font(.subheadline)
                Text("隐私：钥匙和令牌只存手机钥匙串；私密资料进 JustForMe 上锁文件夹；她不会把悄悄话的原话搬到别处。")
                    .font(.subheadline)
            }
        }
        .navigationTitle("法律信息")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AccountView: View {
    var body: some View {
        Form {
            Section("你的账户") {
                LabeledContent("GitHub", value: "sakumori59-ai")
                LabeledContent("RunPod", value: "sakumori59@gmail.com")
                LabeledContent("服务器身体", value: "aep1dcne0d9rvb")
            }
            Section {
                Text("密码、安全和个人资料在各服务自己的页面里改，手机版不存密码。服务器的 key 在「服务器」页填，只进钥匙串。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("你的账户")
        .navigationBarTitleDisplayMode(.inline)
    }
}
