import SwiftUI

/// Pages reachable from the side menu beyond the
/// five tabs. ContentView presents them; the drawer
/// only reports the tap.
enum DrawerDestination: String, Identifiable {
    case status        // 门状态 / 莫栀的状态页
    case server        // 服务器开关与剩余时间
    case justForMe     // 上锁文件夹
    case together      // 一起刷（小电脑浏览器）
    case creation      // 创作（画图/GIF/翻唱/文件/歌单）
    case crypto        // 炒币持仓（只读）
    case ears          // 耳朵
    case dreams        // 梦境日记
    case localBody     // 本地身体状态
    case connectors    // 连接器
    case settings      // 设置
    case archived      // 已归档对话

    var id: String { rawValue }
}

/// Side menu (0.4.6 replica, iuL 录屏逐帧）: slides
/// in from the left and pushes the chat aside.
/// Top: 「莫栀 ∨」. 选项卡： the five tabs (selected
/// = grey capsule). 更多： 连接器. 旁聊列表：
/// conversations, the open one highlighted.
/// 「莫栀的」: her own things (Muse 没有的统一
/// 收纳）. Bottom: 设置齿轮 / 搜索胶囊 / 新建
/// 旁聊圆钮. 0.4.8 (iuL 定）： rows with no real
/// function behind them （频道 WhatsApp、空间、
/// 创建空间） are not shown at all — no
/// decoration rows.
struct SideDrawerView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var chatStore: ChatStore
    @EnvironmentObject private var doorState: DoorStateService
    @EnvironmentObject private var serverStore: ServerStore
    @Binding var selection: RootTab
    let onSelectTab: (RootTab) -> Void
    let onOpenConversation: (UUID) -> Void
    let onNewConversation: () -> Void
    let onDestination: (DrawerDestination) -> Void
    let onSearch: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    tabsSection
                    mozhiSection
                    moreSection
                    sideChatsSection
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
            bottomBar
        }
        .background(theme.drawerBackground)
    }

    // MARK: - Header

    // full-01 量得：顶部只有「莫栀 ∨」大字
    // （22pt），没有头像、没有状态字.
    private var header: some View {
        HStack(spacing: 6) {
            Text("莫栀")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(theme.primaryText)
            Image(systemName: "chevron.down")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.secondaryText)
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 14)
    }

    // MARK: - 选项卡

    private var tabsSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionLabel("选项卡")
            ForEach(RootTab.allCases) { tab in
                drawerRow(icon: tab.icon, title: tab.title,
                          selected: selection == tab) {
                    onSelectTab(tab)
                }
            }
        }
    }

    // MARK: - 莫栀的

    private var mozhiSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionLabel("莫栀的")
            drawerRow(icon: "door.left.hand.open", title: "门",
                      subtitle: doorState.shortStatusLineText) {
                onDestination(.status)
            }
            drawerRow(icon: "server.rack", title: "服务器",
                      subtitle: serverSubtitle) {
                onDestination(.server)
            }
            drawerRow(icon: "lock", title: "JustForMe",
                      subtitle: "上锁的文件夹") {
                onDestination(.justForMe)
            }
            drawerRow(icon: "safari", title: "一起刷",
                      subtitle: "小电脑，她陪你看") {
                onDestination(.together)
            }
            drawerRow(icon: "paintpalette", title: "创作",
                      subtitle: "画图 · GIF · 翻唱 · 文件") {
                onDestination(.creation)
            }
            drawerRow(icon: "chart.line.uptrend.xyaxis", title: "炒币",
                      subtitle: "持仓只读，动作走批准") {
                onDestination(.crypto)
            }
            drawerRow(icon: "ear", title: "耳朵",
                      subtitle: "听一起看的视频和歌") {
                onDestination(.ears)
            }
            drawerRow(icon: "moon.stars", title: "梦和日记",
                      subtitle: dreamSubtitle) {
                onDestination(.dreams)
            }
            drawerRow(icon: "iphone", title: "本地身体",
                      subtitle: "手机这边她的状态") {
                onDestination(.localBody)
            }
        }
    }

    private var serverSubtitle: String {
        if let running = serverStore.sessions.first(where: { $0.endedAt == nil }) {
            let minutes = max(1, Int(Date().timeIntervalSince(running.startedAt) / 60))
            return String(format: "计时中 · 已跑 %d 分钟 · ¥%.2f",
                          minutes, serverStore.todayCost())
        }
        let cost = serverStore.todayCost()
        return cost > 0 ? String(format: "今天已花 ¥%.2f", cost) : "今天没开"
    }

    private var dreamSubtitle: String {
        if let dream = doorState.dreamEntries.max(by: { $0.date < $1.date }) {
            return String(dream.text.prefix(18))
        }
        return "还没同步到昨晚的梦"
    }

    // MARK: - 更多

    private var moreSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionLabel("更多")
            drawerRow(icon: "puzzlepiece.extension", title: "连接器",
                      subtitle: "服务器 · 门 · 语音 · 小手") {
                onDestination(.connectors)
            }
        }
    }

    // MARK: - 旁聊列表

    private var sideChatsSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionLabel("旁聊")
            ForEach(chatStore.conversations.filter { !$0.isArchived }) { conversation in
                drawerRow(icon: conversation.isPinned ? "pin.fill" : "bubble.left",
                          title: conversation.title,
                          subtitle: conversation.lastPreview,
                          selected: conversation.id == chatStore.currentConversationID) {
                    onOpenConversation(conversation.id)
                }
            }
            if chatStore.conversations.contains(where: { $0.isArchived }) {
                drawerRow(icon: "archivebox", title: "已归档",
                          subtitle: "\(chatStore.conversations.filter { $0.isArchived }.count) 个对话") {
                    onDestination(.archived)
                }
            }
        }
    }

    // MARK: - Bottom bar

    // full-01 量得：齿轮 Ø48、搜索胶囊
    // 170×51、新建 Ø48 深色圆（不是蓝的）.
    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button {
                onDestination(.settings)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 20))
                    .foregroundStyle(theme.primaryText)
                    .frame(width: 48, height: 48)
                    .background(theme.surface, in: Circle())
                    .overlay(Circle().stroke(theme.border, lineWidth: 1))
            }
            .accessibilityLabel("设置")

            Button {
                onSearch()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14))
                    Text("搜索")
                        .font(.system(size: 15))
                }
                .foregroundStyle(theme.secondaryText)
                .padding(.horizontal, 16)
                .frame(width: 170, height: 51, alignment: .leading)
                .background(theme.surface, in: Capsule())
                .overlay(Capsule().stroke(theme.border, lineWidth: 1))
            }
            .accessibilityLabel("搜索对话")

            Spacer()

            Button {
                onNewConversation()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(theme.primaryText)
                    .frame(width: 48, height: 48)
                    .background(theme.surface, in: Circle())
                    .overlay(Circle().stroke(theme.border, lineWidth: 1))
            }
            .accessibilityLabel("新建旁聊")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(theme.drawerBackground)
    }

    // MARK: - Rows

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(theme.secondaryText)
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 2)
    }

    private func drawerRow(icon: String, title: String,
                           subtitle: String? = nil,
                           selected: Bool = false,
                           action: @escaping () -> Void) -> some View {
        // full-01 量得：图标 26、标题 17、
        // 行高 54；选中胶囊高 42、圆角 21.
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 24))
                    .foregroundStyle(theme.primaryText)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 17,
                                      weight: selected ? .semibold : .regular))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(minHeight: selected ? 42 : 54)
            .background(selected ? theme.tabSelected : Color.clear,
                        in: RoundedRectangle(cornerRadius: 21))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
