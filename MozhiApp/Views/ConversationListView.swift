import SwiftUI
import UIKit

/// Conversation list (0.4.2 + usage-logic round,
/// Muse-app logic): pinned threads first, then most
/// recent; each row shows the last message preview,
/// a relative time, and an unread badge. Tap opens,
/// leading swipe pins, trailing swipe deletes
/// (confirmed), long-press renames / pins / deletes.
/// Search matches titles and message text. Top bar
/// is title + new-conversation only (0.4.3); brain
/// source lives in 设置/服务器.
struct ConversationListView: View {
    @EnvironmentObject private var chatStore: ChatStore
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var reminderService: ReminderService
    @Binding var showBrowserPage: Bool
    @Binding var browserInitialURL: String?
    @State private var path: [UUID] = []
    @State private var searchText = ""
    @State private var renaming: Conversation?
    @State private var renameText = ""
    @State private var deleting: Conversation?
    @State private var showStatus = false

    private var visibleConversations: [Conversation] {
        searchText.trimmingCharacters(in: .whitespaces).isEmpty
            ? chatStore.conversations
            : chatStore.searchConversations(searchText)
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
            .navigationTitle("莫栀")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    // 0.4.3: title only up top, Muse-style;
                    // brain source lives in 设置/服务器.
                    // 0.4.4: her avatar opens the status
                    // page (iuL: 点开看她的状态页）.
                    HStack(spacing: 8) {
                        Button {
                            showStatus = true
                        } label: {
                            MozhiAvatar(size: 30)
                        }
                        .accessibilityLabel("看莫栀的状态")
                        Text("莫栀").font(.headline)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        chatStore.newConversation()
                        if let id = chatStore.currentConversationID {
                            path = [id]
                        }
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("新对话")
                }
            }
            .navigationDestination(for: UUID.self) { id in
                ChatView(showBrowserPage: $showBrowserPage,
                         browserInitialURL: $browserInitialURL)
                    .navigationTitle(chatStore.conversations
                        .first { $0.id == id }?.title ?? "莫栀")
                    .navigationBarTitleDisplayMode(.inline)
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
                StatusView()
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
        HStack(spacing: 12) {
            ZStack(alignment: .topTrailing) {
                MozhiAvatar(size: 42)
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
                        .font(.body.weight(conversation.unread > 0 ? .semibold : .medium))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)
                }
                Text(conversation.lastPreview ?? "还没聊过")
                    .font(.subheadline)
                    .foregroundStyle(conversation.unread > 0
                                     ? theme.primaryText : theme.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(relativeTime(conversation.updatedAt))
                    .font(.caption)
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
        .padding(.vertical, 4)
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

/// Her avatar (0.4.4): the real candlelit portrait
/// iuL picked (MozhiAvatarImage asset, circle-cropped
/// here). If the asset ever fails to load, fall back
/// to the gardenia-green 栀 disc — never a blank.
struct MozhiAvatar: View {
    @EnvironmentObject private var theme: DayNightTheme
    var size: CGFloat = 36

    var body: some View {
        Group {
            if let portrait = UIImage(named: "MozhiAvatarImage") {
                Image(uiImage: portrait)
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
        .accessibilityHidden(true)
    }
}

/// Creation hub (0.4.2): the making pages that used
/// to crowd the chat toolbar — draw, GIF, cover
/// singing, files, songs. Nothing was removed; it
/// moved to its own tab, Muse-app style.
struct CreationHubView: View {
    @EnvironmentObject private var theme: DayNightTheme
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
