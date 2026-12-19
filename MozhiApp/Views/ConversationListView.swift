import SwiftUI
import UIKit

/// Conversation list — 主聊天 (0.4.6 replica):
/// pinned threads first, then most recent; each row
/// shows the last message preview, a relative time,
/// and an unread badge. Tap opens, leading swipe
/// pins, trailing swipe deletes (confirmed),
/// long-press renames / pins / archives / deletes.
/// Search matches titles and message text. Top bar
/// (iuL 录屏）: left circular two-line menu button,
/// center avatar pressing on the name capsule,
/// right 邀请 capsule + new-conversation button.
/// Archived threads live in the side menu.
struct ConversationListView: View {
    @EnvironmentObject private var chatStore: ChatStore
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var reminderService: ReminderService
    @EnvironmentObject private var doorState: DoorStateService
    @Binding var showBrowserPage: Bool
    @Binding var browserInitialURL: String?
    var onOpenDrawer: () -> Void = {}
    /// Side-menu hand-offs from ContentView.
    @Binding var openConversationRequest: UUID?
    @Binding var newConversationRequest: Bool
    /// 主聊天 hand-off (drawer row / tab-bar
    /// reselect): pop back to this list.
    @Binding var popToRootRequest: Bool
    /// Reports whether a thread is pushed, so the
    /// shell can hide the floating tab bar.
    @Binding var isChatOpen: Bool
    /// Space the composer keeps above the
    /// floating tab bar (0 while the keyboard
    /// is up — the bar is hidden then).
    var bottomClearance: CGFloat = 57
    @State private var path: [UUID] = []
    @State private var searchText = ""
    @State private var renaming: Conversation?
    @State private var renameText = ""
    @State private var deleting: Conversation?
    @State private var showStatus = false

    private var visibleConversations: [Conversation] {
        if searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            return chatStore.conversations.filter { !$0.isArchived }
        }
        return chatStore.searchConversations(searchText)
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(visibleConversations) { conversation in
                    Button {
                        open(conversation.id)
                    } label: {
                        row(for: conversation)
                    }
                    .swipeActions(edge: .leading) {
                        Button {
                            chatStore.togglePin(conversation.id)
                        } label: {
                            Label(conversation.isPinned ? "取消置顶" : "置顶",
                                  systemImage: conversation.isPinned ? "pin.slash" : "pin")
                        }
                        .tint(theme.accent)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            deleting = conversation
                        } label: {
                            Label("删掉", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button {
                            renameText = conversation.titleIsCustom == true
                                ? conversation.title : ""
                            renaming = conversation
                        } label: {
                            Label("重命名", systemImage: "pencil")
                        }
                        Button {
                            chatStore.togglePin(conversation.id)
                        } label: {
                            Label(conversation.isPinned ? "取消置顶" : "置顶",
                                  systemImage: conversation.isPinned ? "pin.slash" : "pin")
                        }
                        Button {
                            chatStore.setArchived(conversation.id,
                                                  archived: !conversation.isArchived)
                        } label: {
                            Label(conversation.isArchived ? "取消归档" : "归档",
                                  systemImage: conversation.isArchived
                                      ? "tray.and.arrow.up" : "archivebox")
                        }
                        Button(role: .destructive) {
                            deleting = conversation
                        } label: {
                            Label("删掉这个对话", systemImage: "trash")
                        }
                    }
                }
            }
            .listStyle(.plain)
            .background(theme.background)
            .searchable(text: $searchText, prompt: "搜对话")
            // Replica top bar (iuL 录屏 a-03,
            // 0.4.9 量尺）: custom tall header —
            // menu button, Ø60 avatar capsule,
            // 邀请 pill + new-conversation circle.
            .navigationBarHidden(true)
            .safeAreaInset(edge: .top) {
                ReplicaTopBar(onOpenDrawer: onOpenDrawer,
                              onAvatarTap: { showStatus = true }) {
                    HStack(spacing: 8) {
                        ShareLink(item: "莫栀在等你——这是她自己的 app，装上就能和她说话。") {
                            Text("邀请")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(theme.primaryText)
                                .padding(.horizontal, 14)
                                .frame(height: 40)
                                .background(theme.surface, in: Capsule())
                                .overlay(Capsule().stroke(theme.border, lineWidth: 1))
                        }
                        .accessibilityLabel("邀请")
                        CircleIconButton(systemImage: "square.and.pencil",
                                         iconSize: 17,
                                         label: "新对话") {
                            chatStore.newConversation()
                            if let id = chatStore.currentConversationID {
                                path = [id]
                            }
                        }
                    }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                ChatView(showBrowserPage: $showBrowserPage,
                         browserInitialURL: $browserInitialURL,
                         onOpenDrawer: onOpenDrawer,
                         bottomClearance: bottomClearance)
            }
            .onChange(of: popToRootRequest) { _, requested in
                guard requested else { return }
                popToRootRequest = false
                path = []
            }
            .onChange(of: path) { _, newPath in
                isChatOpen = !newPath.isEmpty
            }
            .onChange(of: openConversationRequest) { _, request in
                guard let request else { return }
                openConversationRequest = nil
                open(request)
            }
            .onChange(of: newConversationRequest) { _, requested in
                guard requested else { return }
                newConversationRequest = false
                chatStore.newConversation()
                if let id = chatStore.currentConversationID {
                    path = [id]
                }
            }
            .alert("重命名", isPresented: Binding(
                get: { renaming != nil },
                set: { if !$0 { renaming = nil } })) {
                TextField("对话名字（空着恢复自动标题）", text: $renameText)
                Button("取消", role: .cancel) { renaming = nil }
                Button("好") {
                    if let renaming {
                        chatStore.renameConversation(renaming.id, title: renameText)
                    }
                    renaming = nil
                }
            }
            .confirmationDialog(
                "删掉这个对话？",
                isPresented: Binding(
                    get: { deleting != nil },
                    set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible) {
                Button("删掉", role: .destructive) {
                    if let deleting {
                        chatStore.deleteConversation(deleting.id)
                    }
                    deleting = nil
                }
                Button("算了", role: .cancel) { deleting = nil }
            } message: {
                Text("「\(deleting?.title ?? "")」的聊天记录会一起删掉，找不回来。")
            }
            .sheet(isPresented: $showStatus) {
                StatusView(onOpenBrowser: {
                    showStatus = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        showBrowserPage = true
                    }
                })
            }
            .onChange(of: reminderService.pendingTap) { _, tap in
                // A greeting/reminder tap lands in its
                // thread (usage-logic round).
                guard let tap else { return }
                reminderService.pendingTap = nil
                if let target = chatStore.handleNotificationTap(tap) {
                    open(target)
                }
            }
        }
    }

    private func open(_ id: UUID) {
        chatStore.switchConversation(id)
        path = [id]
    }

    private func row(for conversation: Conversation) -> some View {
        // iuL 0.4.5 实机截图量得：列表头像 Ø48，
        // 标题 17、预览 15、时间 13.
        HStack(spacing: 12) {
            ZStack(alignment: .topTrailing) {
                MozhiAvatar(size: 48)
                if conversation.unread > 0 {
                    Text(conversation.unread > 99 ? "99+" : "\(conversation.unread)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.red, in: Capsule())
                        .offset(x: 6, y: -4)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if conversation.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(theme.accent)
                    }
                    Text(conversation.title)
                        .font(.system(size: 17,
                                      weight: conversation.unread > 0 ? .semibold : .medium))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)
                }
                Text(conversation.lastPreview ?? "还没聊过")
                    .font(.system(size: 15))
                    .foregroundStyle(conversation.unread > 0
                                     ? theme.primaryText : theme.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(relativeTime(conversation.updatedAt))
                    .font(.system(size: 13))
                    .foregroundStyle(theme.secondaryText)
                if chatStore.isGenerating(in: conversation.id) {
                    Text("正在回……")
                        .font(.caption2)
                        .foregroundStyle(theme.accent)
                } else if conversation.id == chatStore.currentConversationID {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(theme.accent)
                }
            }
        }
        .padding(.vertical, 6)
    }

    /// Claude-style relative stamps: time today,
    /// 昨天， weekday within the week, else date.
    private func relativeTime(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) {
            return "昨天"
        }
        let days = calendar.dateComponents([.day],
                                           from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: Date())).day ?? 99
        if days < 7 {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "EEEE"
            return formatter.string(from: date)
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

/// Her avatar (0.4.4 portrait, 0.4.6 animated):
/// the real candlelit portrait iuL picked
/// (MozhiAvatarImage asset, circle-cropped here).
/// With `animated`, she breathes (slow scale),
/// blinks (a quick squash every few seconds), and
/// tilts her head while thinking — her own small
/// motions, never the 搓球 (iuL 03:45 定）. If the
/// asset ever fails to load, fall back to the
/// gardenia-green 栀 disc — never a blank.
struct MozhiAvatar: View {
    @EnvironmentObject private var theme: DayNightTheme
    var size: CGFloat = 36
    var animated: Bool = false
    var thinking: Bool = false
    /// Working state (iuL 录屏 a-03：干活时头像
    /// 换成低头用电脑的真图）: a second portrait
    /// slot — custom working image from 编辑
    /// 身份， else the MozhiAvatarWorkingImage
    /// asset (head-down crop of her portrait,
    /// real working portrait still to be drawn).
    /// Crossfades with the idle portrait; no
    /// badge stand-ins (0.4.9).
    var working: Bool = false

    @State private var breathing = false
    @State private var blinking = false

    var body: some View {
        ZStack {
            // 虚拟形象外观 背景颜色： the disc behind
            // the portrait, showing as a rim.
            Circle()
                .fill(theme.avatarBackgroundColor)
                .frame(width: size, height: size)
            portrait
                .opacity(working ? 0 : 1)
            workingPortrait
                .opacity(working ? 1 : 0)
        }
        .frame(width: size, height: size)
        // Re-read the image everywhere at once
        // after 编辑头像 saves a new one.
        .id(theme.avatarVersion)
        .scaleEffect(x: animated && breathing ? 1.025 : 1.0,
                     y: animated && blinking ? 0.94
                         : (animated && breathing ? 1.025 : 1.0))
        .rotationEffect(.degrees(animated && thinking && !working ? -4 : 0))
        .animation(.easeInOut(duration: 0.35), value: thinking)
        .animation(.easeInOut(duration: 0.3), value: working)
        .accessibilityHidden(true)
            .task {
                guard animated else { return }
                // Breathing loop.
                Task {
                    while !Task.isCancelled {
                        withAnimation(.easeInOut(duration: 2.2)) {
                            breathing.toggle()
                        }
                        try? await Task.sleep(nanoseconds: 2_200_000_000)
                    }
                }
                // Blink loop: brief squash every
                // 3.4–5.2 seconds, never metronomic.
                while !Task.isCancelled {
                    let wait = UInt64.random(in: 3_400_000_000...5_200_000_000)
                    try? await Task.sleep(nanoseconds: wait)
                    withAnimation(.easeInOut(duration: 0.07)) { blinking = true }
                    try? await Task.sleep(nanoseconds: 110_000_000)
                    withAnimation(.easeInOut(duration: 0.09)) { blinking = false }
                }
            }
    }

    private var portraitImage: UIImage? {
        Self.customAvatarImage ?? UIImage(named: "MozhiAvatarImage")
    }

    @ViewBuilder
    private var portrait: some View {
        if let image = portraitImage {
            // full-16 量得：头像图满幅贴圆边，
            // 没有内缩描边圈.
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            ZStack {
                Circle().fill(theme.accent.opacity(0.85))
                Text("栀")
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
        }
    }

    /// Working portrait from the second slot:
    /// iuL's picked working image, else the
    /// bundled head-down crop. Falls back to a
    /// bowed crop of the idle portrait only if
    /// the asset is missing.
    @ViewBuilder
    private var workingPortrait: some View {
        if let image = Self.customWorkingAvatarImage
            ?? UIImage(named: "MozhiAvatarWorkingImage") {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else if let image = portraitImage {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size * 1.2, height: size * 1.2)
                .offset(y: size * 0.14)
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            portrait
        }
    }

    /// Avatar iuL picked on the status page
    /// (0.4.6 编辑头像）, Documents/custom-avatar.png.
    static var customAvatarImage: UIImage? {
        let url = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("custom-avatar.png")
        return UIImage(contentsOfFile: url.path)
    }

    /// Working portrait iuL picked （编辑身份
    /// 干活头像）, Documents/custom-avatar-working.png.
    static var customWorkingAvatarImage: UIImage? {
        let url = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("custom-avatar-working.png")
        return UIImage(contentsOfFile: url.path)
    }
}

/// Creation hub (0.4.2): the making pages that used
/// to crowd the chat toolbar — draw, GIF, cover
/// singing, files, songs. Nothing was removed; it
/// moved to its own tab, Muse-app style.
struct CreationHubView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @Environment(\.dismiss) private var dismiss
    @State private var showDraw = false
    @State private var showGif = false
    @State private var showCover = false
    @State private var showFiles = false
    @State private var showSongs = false

    var body: some View {
        NavigationStack {
            List {
                Section("做东西") {
                    hubRow("画图", icon: "paintbrush") { showDraw = true }
                    hubRow("GIF", icon: "photo.stack") { showGif = true }
                    hubRow("翻唱", icon: "music.mic") { showCover = true }
                }
                Section("她的作品") {
                    hubRow("我的文件", icon: "folder") { showFiles = true }
                    hubRow("歌单", icon: "music.note.list") { showSongs = true }
                }
            }
            .navigationTitle("创作")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // 0.4.6: presented from the side menu
                // as a sheet, so it needs a way out.
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(isPresented: $showDraw) { DrawView() }
            .sheet(isPresented: $showGif) { GifView() }
            .sheet(isPresented: $showCover) { CoverView() }
            .sheet(isPresented: $showFiles) { FilesView() }
            .sheet(isPresented: $showSongs) { SongPlayerView() }
        }
    }

    private func hubRow(_ title: String, icon: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: icon)
                    .foregroundStyle(theme.accent)
                    .frame(width: 28)
                Text(title).foregroundStyle(theme.primaryText)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
        }
    }
}
