import SwiftUI

/// 连接器 Connectors (0.4.6 replica, iuL 录屏）:
/// search, 可连接 / 已连接 segmented switch,
/// featured cards, categories with 查看全部.
/// The catalog reflects her real connections on
/// this phone — server body, the door, Fish
/// voice, the 小电脑 browser, files — each row
/// 查看 leads to the page that owns it, and the
/// detail sheet states what it can access before
/// anything is connected.
struct ConnectorsView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var doorState: DoorStateService
    @EnvironmentObject private var serverBrain: ServerBrainService
    @Environment(\.dismiss) private var dismiss
    var onDestination: (DrawerDestination) -> Void = { _ in }

    @State private var segment: Segment = .connected
    @State private var searchText = ""
    @State private var detail: Connector?
    @State private var expandedCategories: Set<String> = []

    enum Segment: String, CaseIterable {
        case available = "可连接"
        case connected = "已连接"
    }

    private struct Connector: Identifiable {
        let id: String
        let name: String
        let icon: String
        let summary: String
        let access: String
        let category: String
        let connected: Bool
        let destination: DrawerDestination?
        let featured: Bool
        /// Her own connectors carry the grey
        /// 「自定义」subtext (iuL 录屏 full-04).
        var isCustom: Bool = false
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                segmentPicker
                List {
                    if segment == .connected {
                        connectedSection
                    } else {
                        availableSection
                    }
                }
                .listStyle(.insetGrouped)
                .background(theme.background)
                .searchable(text: $searchText, prompt: "搜索连接器")
            }
            .background(theme.background)
            .navigationTitle("连接器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(item: $detail) { connector in
                detailSheet(connector)
            }
        }
    }

    private var segmentPicker: some View {
        HStack(spacing: 2) {
            ForEach(Segment.allCases, id: \.self) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { segment = item }
                } label: {
                    Text(item.rawValue)
                        .font(.subheadline.weight(segment == item ? .semibold : .regular))
                        .foregroundStyle(segment == item
                                         ? theme.primaryText : theme.secondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(segment == item ? theme.tabSelected : Color.clear,
                                    in: Capsule())
                }
            }
        }
        .padding(3)
        .background(theme.surface, in: Capsule())
        .overlay(Capsule().stroke(theme.border, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var catalog: [Connector] {
        [
            Connector(
                id: "server-body", name: "服务器身体", icon: "server.rack",
                summary: "RunPod 双卡：72B 脑子 + 器官",
                access: "聊天走服务器身体时，你的话会发到服务器生成回复；key 只存手机钥匙串。",
                category: "她的身体",
                connected: serverBrain.source == .server,
                destination: .server, featured: true, isCustom: true),
            Connector(
                id: "door", name: "门 · 状态核心", icon: "door.left.hand.open",
                summary: doorState.statusLineText,
                access: "同步共享记忆、梦和日记；云端留完整副本，服务器只放运行副本。",
                category: "她的身体",
                connected: doorState.syncState == .online,
                destination: .status, featured: true, isCustom: true),
            Connector(
                id: "fish-voice", name: "Fish 克隆音色", icon: "waveform",
                summary: "她的说话声音，联网合成",
                access: "朗读时把要读的文字发给 Fish 合成；不绑卡不充值。",
                category: "她的身体",
                connected: true,
                destination: nil, featured: false, isCustom: true),
            Connector(
                id: "xiaoshou", name: "小手 · 一起刷", icon: "safari",
                summary: "小电脑浏览器，她陪你看页面",
                access: "只读浏览；点赞、发帖、私信这类改变账号状态的动作都要你先点头。",
                category: "一起玩",
                connected: true,
                destination: .together, featured: false, isCustom: true),
            Connector(
                id: "files", name: "文件与资源库", icon: "folder",
                summary: "她写的文件、你的上传、她的歌",
                access: "只看 app 自己的文件夹；她写文件前要你批准。",
                category: "效率提升",
                connected: true,
                destination: nil, featured: false),
            Connector(
                id: "reminders", name: "提醒", icon: "bell",
                summary: "她给你设的提醒和早晚联系",
                access: "系统通知权限；她提的提醒要你点头才生效。",
                category: "效率提升",
                connected: true,
                destination: .status, featured: false),
            Connector(
                id: "crypto", name: "炒币盯盘", icon: "chart.line.uptrend.xyaxis",
                summary: "云端钩子盯盘，手机只读展示",
                access: "手机不下单；下单和授权都在云端走批准流程。",
                category: "财务",
                connected: true,
                destination: .crypto, featured: false, isCustom: true),
            Connector(
                id: "whatsapp", name: "WhatsApp 备门", icon: "message",
                summary: "随身能敲到的门，快聊走悄悄话",
                access: "只用于你和她聊天，不读你的联系人或群聊。",
                category: "社交",
                connected: true,
                destination: nil, featured: false, isCustom: true),
            Connector(
                id: "calendar", name: "日历", icon: "calendar",
                summary: "还没接",
                access: "接上之后她能看你的日程安排，帮你记事和提醒。",
                category: "你的设备",
                connected: false,
                destination: nil, featured: false),
            Connector(
                id: "photos", name: "相册", icon: "photo",
                summary: "发图给她看时用",
                access: "只在你挑图发送时读那一张，不翻你的相册。",
                category: "你的设备",
                connected: false,
                destination: nil, featured: false),
        ]
    }

    private var filtered: [Connector] {
        let needle = searchText.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return catalog }
        return catalog.filter {
            $0.name.contains(needle) || $0.summary.contains(needle)
                || $0.category.contains(needle)
        }
    }

    @ViewBuilder
    private var connectedSection: some View {
        let connected = filtered.filter { $0.connected }
        if connected.isEmpty {
            Section {
                emptyRow(title: "没有已连接的",
                         detail: "去「可连接」里看看能接什么。")
            }
        } else {
            // One whole card (iuL 录屏 full-04):
            // rows share a single dark surface
            // with hairline separators.
            Section {
                ForEach(connected) { connector in
                    connectedRow(connector)
                        .listRowBackground(theme.card)
                        .listRowSeparatorTint(theme.separator)
                }
            }
        }
    }

    @ViewBuilder
    private var availableSection: some View {
        let featured = filtered.filter { $0.featured }
        if !featured.isEmpty {
            Section("精选") {
                ForEach(featured) { connector in
                    featuredCard(connector)
                }
            }
        }
        let categories = ["她的身体", "一起玩", "效率提升", "财务", "社交", "你的设备"]
        ForEach(categories, id: \.self) { category in
            let rows = filtered.filter { $0.category == category }
            if !rows.isEmpty {
                Section {
                    ForEach(expandedCategories.contains(category)
                            ? rows : Array(rows.prefix(3))) { connector in
                        connectorRow(connector)
                    }
                } header: {
                    HStack {
                        Text(category)
                        Spacer()
                        if rows.count > 3 {
                            Button(expandedCategories.contains(category)
                                   ? "收起" : "查看全部 >") {
                                if expandedCategories.contains(category) {
                                    expandedCategories.remove(category)
                                } else {
                                    expandedCategories.insert(category)
                                }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.museBlue)
                        }
                    }
                }
            }
        }
    }

    /// Connected row (iuL 录屏 full-04): rounded
    /// icon tile, name, grey 「自定义」under her
    /// own connectors, chevron at the end.
    private func connectedRow(_ connector: Connector) -> some View {
        Button {
            detail = connector
        } label: {
            HStack(spacing: 12) {
                Image(systemName: connector.icon)
                    .font(.system(size: 17))
                    .foregroundStyle(theme.museBlue)
                    .frame(width: 38, height: 38)
                    .background(theme.background,
                                in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9)
                        .stroke(theme.border, lineWidth: 0.5))
                VStack(alignment: .leading, spacing: 1) {
                    Text(connector.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.primaryText)
                    if connector.isCustom {
                        Text("自定义")
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.secondaryText)
            }
            .padding(.vertical, 3)
        }
        .buttonStyle(.plain)
    }

    private func connectorRow(_ connector: Connector) -> some View {
        Button {
            detail = connector
        } label: {
            HStack(spacing: 12) {
                Image(systemName: connector.icon)
                    .foregroundStyle(theme.museBlue)
                    .frame(width: 38, height: 38)
                    .background(theme.background, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(connector.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.primaryText)
                    Text(connector.summary)
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                }
                Spacer()
                Text(connector.connected ? "查看" : "连接")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.museBlue)
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }

    private func featuredCard(_ connector: Connector) -> some View {
        Button {
            detail = connector
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(connector.name)
                        .font(.headline)
                        .foregroundStyle(theme.primaryText)
                    Text(connector.summary)
                        .font(.subheadline)
                        .foregroundStyle(theme.secondaryText)
                    Text(connector.connected ? "已连接" : "未连接")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(connector.connected ? .green : theme.secondaryText)
                }
                Spacer()
                Image(systemName: connector.icon)
                    .font(.system(size: 34))
                    .foregroundStyle(theme.museBlue)
            }
            .padding(12)
            .background(theme.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func detailSheet(_ connector: Connector) -> some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: connector.icon)
                        .font(.system(size: 26))
                        .foregroundStyle(theme.museBlue)
                        .frame(width: 52, height: 52)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(connector.name)
                            .font(.headline)
                            .foregroundStyle(theme.primaryText)
                        Text(connector.connected ? "已连接" : "未连接")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(connector.connected ? .green : theme.secondaryText)
                    }
                }
                Text(connector.summary)
                    .font(.subheadline)
                    .foregroundStyle(theme.primaryText)
                VStack(alignment: .leading, spacing: 6) {
                    Text("它能访问什么")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.primaryText)
                    Text(connector.access)
                        .font(.subheadline)
                        .foregroundStyle(theme.secondaryText)
                }
                if let destination = connector.destination {
                    Button {
                        detail = nil
                        onDestination(destination)
                    } label: {
                        Text("打开")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(theme.museBlue, in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(.white)
                    }
                } else if !connector.connected {
                    Text("这个还没接上。接的时候会先告诉你它能访问什么，你点头才接。")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(theme.background)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { detail = nil }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func emptyRow(title: String, detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "puzzlepiece.extension")
                .font(.system(size: 24))
                .foregroundStyle(theme.secondaryText)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.primaryText)
            Text(detail)
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .listRowBackground(Color.clear)
    }
}
