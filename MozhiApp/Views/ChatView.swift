import SwiftUI

/// Chat page (0.4.3, Muse-style clean): the top
/// bar is just back + title (small avatar), the
/// composer is just 「+」/field/voice/send. Files
/// moved to 创作， read-aloud to Settings +
/// long-press, drawing to 创作， the browser to
/// 陪刷 — nothing was removed, entries moved.
/// Scroll behaviour from the usage-logic round is
/// unchanged: new messages auto-scroll only while
/// iuL is at the bottom, earlier messages load in
/// windows without a jump, same-minute timestamps
/// merge, day changes get a centered divider.
struct ChatView: View {
    @EnvironmentObject private var chatStore: ChatStore
    @EnvironmentObject private var doorState: DoorStateService
    @EnvironmentObject private var creationTools: CreationTools
    @EnvironmentObject private var reminderService: ReminderService
    @EnvironmentObject private var songLibrary: SongLibrary
    @EnvironmentObject private var coverService: CoverService
    @EnvironmentObject private var theme: DayNightTheme
    @Environment(\.dismiss) private var dismiss
    @Binding var showBrowserPage: Bool
    /// URL a tapped search/citation link asks the browser to open.
    @Binding var browserInitialURL: String?
    /// Opens the side menu (0.4.6 shell).
    var onOpenDrawer: () -> Void = {}

    @State private var showSearch = false
    @State private var showStatus = false
    @State private var showCopiedToast = false
    @State private var renamingThread = false
    @State private var renameText = ""
    @State private var deletingThread = false
    /// How many of the newest messages are rendered;
    /// grows when iuL scrolls to the top.
    @State private var visibleCount = 60
    @State private var isAtBottom = true
    @State private var didRestorePosition = false
    @State private var viewportHeight: CGFloat = 800
    /// Last scroll anchor written to the store, so
    /// preference churn does not rewrite it.
    @State private var lastReportedAnchor: UUID?

    private var conversationID: UUID? { chatStore.currentConversationID }

    private var currentConversation: Conversation? {
        chatStore.conversations.first { $0.id == conversationID }
    }

    private var currentTitle: String {
        currentConversation?.title ?? "莫栀"
    }

    /// ••• thread menu (iuL 录屏：日期头 +
    /// 重命名/置顶/归档/删除）.
    private var threadMenu: some View {
        Menu {
            if let conversation = currentConversation {
                Text("创建于 \(conversation.createdAt.formatted(date: .abbreviated, time: .shortened))")
                Divider()
                Button {
                    dismiss()
                } label: {
                    Label("回对话列表", systemImage: "chevron.left")
                }
                Button {
                    renameText = conversation.titleIsCustom == true
                        ? conversation.title : ""
                    renamingThread = true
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
                    dismiss()
                } label: {
                    Label(conversation.isArchived ? "取消归档" : "归档",
                          systemImage: conversation.isArchived
                              ? "tray.and.arrow.up" : "archivebox")
                }
                Button(role: .destructive) {
                    deletingThread = true
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(theme.primaryText)
                .frame(width: ReplicaMetrics.circleButton,
                       height: ReplicaMetrics.circleButton)
                .background(theme.surface, in: Circle())
                .overlay(Circle().stroke(theme.border, lineWidth: 1))
        }
        .accessibilityLabel("对话选项")
    }

    private var visibleMessages: [ChatMessage] {
        Array(chatStore.messages.suffix(visibleCount))
    }

    private var draftBinding: Binding<String> {
        Binding(
            get: { conversationID.map { chatStore.draft(for: $0) } ?? "" },
            set: { newValue in
                if let conversationID {
                    chatStore.setDraft(newValue, for: conversationID)
                }
            })
    }

    var body: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottom) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if chatStore.messages.count > visibleCount {
                            loadEarlierRow(proxy: proxy)
                        }
                        ForEach(Array(visibleMessages.enumerated()),
                                id: \.element.id) { index, message in
                            if showsTimestamp(at: index) {
                                timestampSeparator(for: message.createdAt)
                            }
                            MessageRow(message: message,
                                       
                                       onCopied: {
                                           withAnimation(.easeOut(duration: 0.15)) {
                                               showCopiedToast = true
                                           }
                                           DispatchQueue.main.asyncAfter(
                                               deadline: .now() + 1.4) {
                                               withAnimation(.easeIn(duration: 0.2)) {
                                                   showCopiedToast = false
                                               }
                                           }
                                       })
                                .id(message.id)
                                .background(
                                    GeometryReader { geo in
                                        Color.clear.preference(
                                            key: MessageTopKey.self,
                                            value: [message.id:
                                                geo.frame(in: .named("chatScroll")).minY])
                                    })
                        }
                        if chatStore.isGenerating {
                            generatingRow
                                .id("generating")
                        }
                        if chatStore.isDrawing {
                            statusRow(text: "莫栀在画……")
                                .id("drawing")
                        }
                        bottomSentinel
                    }
                    .padding(.vertical, 8)
                    .scrollTargetLayout()
                }
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { viewportHeight = geo.size.height }
                            .onChange(of: geo.size.height) { _, height in
                                viewportHeight = height
                            }
                    }
                )
                .coordinateSpace(name: "chatScroll")
                // iOS 17 scroll-anchor tracking (the
                // iOS 18 visibility API is unavailable):
                // each rendered row reports its top in
                // the scroll coordinate space; the
                // topmost row inside the viewport is
                // remembered, so re-entry lands back
                // where he left off.
                .onPreferenceChange(MessageTopKey.self) { tops in
                    guard let conversationID else { return }
                    let inView = tops.filter {
                        $0.value >= -40 && $0.value < viewportHeight
                    }
                    let anchor = inView.min(by: { $0.value < $1.value })?.key
                        ?? tops.filter { $0.value < viewportHeight }
                            .max(by: { $0.value < $1.value })?.key
                    if let anchor, anchor != lastReportedAnchor {
                        lastReportedAnchor = anchor
                        chatStore.setScrollAnchor(anchor, for: conversationID)
                    }
                }
                .onChange(of: chatStore.messages.count) { _, _ in
                    if isAtBottom { scrollToBottom(proxy) }
                }
                .onChange(of: chatStore.streamingText) { _, _ in
                    if isAtBottom { scrollToBottom(proxy) }
                }
                .onChange(of: chatStore.isGenerating) { _, generating in
                    if generating || isAtBottom { scrollToBottom(proxy) }
                }
                .onAppear {
                    if let conversationID {
                        chatStore.setOpenConversation(conversationID)
                    }
                    restorePosition(proxy)
                }
                .onDisappear {
                    chatStore.setOpenConversation(nil)
                }

                if !isAtBottom {
                    // Replica: blue circular
                    // back-to-bottom button (iuL 录屏）.
                    Button {
                        scrollToBottom(proxy)
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(theme.museBlue, in: Circle())
                            .shadow(color: .black.opacity(0.2), radius: 5, y: 2)
                    }
                    .accessibilityLabel("回到底部")
                    .padding(.bottom, 10)
                }

                if showCopiedToast {
                    Text("已复制到剪贴板")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.78), in: Capsule())
                        .padding(.bottom, 18)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                ComposerView(draft: draftBinding,
                             conversationTitle: currentTitle,
                             isGenerating: chatStore.isGenerating,
                             onSend: send,
                             onStop: { chatStore.stopGenerating() },
                             onSearchTap: { showSearch = true },
                             onPhotoSend: { image, caption in
                                 isAtBottom = true
                                 chatStore.sendImage(image, caption: caption)
                             },
                             onFileSend: { url, caption in
                                 isAtBottom = true
                                 chatStore.sendFile(url: url, caption: caption)
                             })
            }
        }
        .background(theme.background)
        // Replica top bar (iuL 录屏 a-03 /
        // full-16, 0.4.9 量尺）: the Ø60 avatar
        // capsule header is 86–108pt tall — a
        // system toolbar cannot hold it, so the
        // bar is a custom top inset and the
        // navigation bar stays hidden. The
        // capsule carries her name, not the
        // thread title; the title lives in the
        // ••• menu and the conversation list.
        .navigationBarHidden(true)
        .safeAreaInset(edge: .top) {
            ReplicaTopBar(onOpenDrawer: onOpenDrawer,
                          onAvatarTap: { showStatus = true }) {
                threadMenu
            }
        }
        .alert("重命名", isPresented: $renamingThread) {
            TextField("对话名字（空着恢复自动标题）", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("好") {
                if let conversationID {
                    chatStore.renameConversation(conversationID, title: renameText)
                }
            }
        }
        .confirmationDialog("删掉这个对话？",
                            isPresented: $deletingThread,
                            titleVisibility: .visible) {
            Button("删掉", role: .destructive) {
                if let conversationID {
                    chatStore.deleteConversation(conversationID)
                }
                dismiss()
            }
            Button("算了", role: .cancel) {}
        } message: {
            Text("「\(currentTitle)」的聊天记录会一起删掉，找不回来。")
        }
        // Citation links open in her browser, not Safari.
        .environment(\.openURL, OpenURLAction { url in
            browserInitialURL = url.absoluteString
            showBrowserPage = true
            return .handled
        })
        .alert(item: $creationTools.pendingWrite) { pending in
            Alert(title: Text(pending.isEdit ? "她想改文件" : "她想写个文件"),
                  message: Text("「\(pending.name)」\n\(pending.preview)"),
                  primaryButton: .default(Text("写入")) {
                      creationTools.confirmPendingWrite()
                  },
                  secondaryButton: .cancel(Text("不要")) {
                      creationTools.rejectPendingWrite()
                  })
        }
        .alert(item: $reminderService.pendingReminder) { pending in
            Alert(title: Text("她想给你设个提醒"),
                  message: Text("\(pending.whenText)\n「\(pending.text)」"),
                  primaryButton: .default(Text("设上")) {
                      reminderService.confirmPendingReminder()
                  },
                  secondaryButton: .cancel(Text("不要")) {
                      reminderService.rejectPendingReminder()
                  })
        }
        .sheet(isPresented: $showStatus) {
            StatusView(onOpenBrowser: {
                showStatus = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    showBrowserPage = true
                }
            })
        }
        .sheet(isPresented: $showSearch) {
            SearchView { url in
                browserInitialURL = url
                showBrowserPage = true
            }
        }
        .sheet(item: $songLibrary.playerRequest) { _ in
            SongPlayerView()
        }
        .sheet(isPresented: Binding(
            get: { coverService.coverRequestTitle != nil },
            set: { if !$0 { coverService.coverRequestTitle = nil } })) {
            CoverView()
        }
    }

    // MARK: - Scroll behaviour

    /// Invisible marker at the very bottom; its
    /// position in the scroll coordinate space tells
    /// us whether iuL is at the bottom.
    private var bottomSentinel: some View {
        GeometryReader { geo in
            Color.clear
                .onChange(of: geo.frame(in: .named("chatScroll")).minY) { _, minY in
                    // The sentinel sits at the content
                    // end; its top inside the visible
                    // band (plus a small slack) means
                    // iuL is at the bottom.
                    isAtBottom = minY < viewportHeight + 60
                }
                .onAppear {
                    isAtBottom = geo.frame(in: .named("chatScroll")).minY
                        < viewportHeight + 60
                }
        }
        .frame(height: 1)
        .id("bottom")
    }

    private func restorePosition(_ proxy: ScrollViewProxy) {
        guard !didRestorePosition else { return }
        didRestorePosition = true
        if let conversationID,
           let anchor = chatStore.scrollAnchor(for: conversationID),
           chatStore.messages.contains(where: { $0.id == anchor }) {
            // Make sure the anchor is inside the
            // rendered window before scrolling to it.
            if let index = chatStore.messages.firstIndex(where: { $0.id == anchor }) {
                visibleCount = max(visibleCount, chatStore.messages.count - index)
            }
            proxy.scrollTo(anchor, anchor: .top)
        } else {
            scrollToBottom(proxy, animated: false)
        }
    }

    private func loadEarlierRow(proxy: ScrollViewProxy) -> some View {
        Button {
            let anchorID = visibleMessages.first?.id
            visibleCount += 60
            // Re-anchor on the previously first
            // visible message so the view does not
            // jump when earlier rows are prepended.
            DispatchQueue.main.async {
                if let anchorID {
                    proxy.scrollTo(anchorID, anchor: .top)
                }
            }
        } label: {
            Text("加载更早的消息")
                .font(.footnote.weight(.medium))
                .foregroundStyle(theme.accent)
                .padding(.vertical, 8)
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        let action = {
            if chatStore.isGenerating {
                proxy.scrollTo("generating", anchor: .bottom)
            } else if let last = chatStore.messages.last {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
        if animated {
            withAnimation(.easeOut(duration: 0.2)) { action() }
        } else {
            action()
        }
        isAtBottom = true
    }

    // MARK: - Time grouping

    /// Centered timestamp separators (iuL 录屏
    /// full-06: plain grey 13pt 「12月12日
    /// 02:53」, no pill): shown at a day change
    /// or after a ≥15-minute gap.
    private func showsTimestamp(at index: Int) -> Bool {
        let messages = visibleMessages
        guard index < messages.count else { return false }
        if index == 0 { return true }
        let previous = messages[index - 1].createdAt
        let current = messages[index].createdAt
        if !Calendar.current.isDate(current, inSameDayAs: previous) {
            return true
        }
        return current.timeIntervalSince(previous) >= 15 * 60
    }

    private func timestampSeparator(for date: Date) -> some View {
        let calendar = Calendar.current
        let label: String
        if calendar.isDateInToday(date) {
            label = "今天 " + date.formatted(date: .omitted, time: .shortened)
        } else if calendar.isDateInYesterday(date) {
            label = "昨天 " + date.formatted(date: .omitted, time: .shortened)
        } else {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "M月d日 HH:mm"
            label = formatter.string(from: date)
        }
        return Text(label)
            .font(.system(size: 13))
            .foregroundStyle(theme.secondaryText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
    }

    // MARK: - Generating indicator

    /// Streaming display: before the first visible
    /// token, the 正在输入 indicator; once spoken
    /// text starts forming, her partial words stream
    /// in. Think content is never shown.
    @ViewBuilder
    private var generatingRow: some View {
        // a-03 量得：思考胶囊贴左缘 16pt，
        // 旁边没有头像.
        if chatStore.streamingText.isEmpty {
            HStack {
                TypingDots()
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 5)
        } else {
            HStack {
                Text(chatStore.streamingText)
                    .font(.system(size: 17))
                    .lineSpacing(5)
                    .foregroundStyle(theme.primaryText)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    .background(theme.herBubble,
                                in: RoundedRectangle(cornerRadius: 24))
                    .frame(maxWidth: 344, alignment: .leading)
                Spacer(minLength: 30)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 5)
        }
    }

    private func statusRow(text: String) -> some View {
        HStack {
            Text(text)
                .font(.system(size: 15))
                .foregroundStyle(theme.secondaryText)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(theme.herBubble, in: Capsule())
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
    }

    private func send() {
        let text = draftBinding.wrappedValue
        draftBinding.wrappedValue = ""
        // Sending always lands at the bottom.
        isAtBottom = true
        chatStore.send(text)
    }
}

/// Row-top positions in the scroll coordinate space,
/// keyed by message id (iOS 17 replacement for the
/// iOS 18 scroll-target visibility API).
private struct MessageTopKey: PreferenceKey {
    static var defaultValue: [UUID: CGFloat] { [:] }

    static func reduce(value: inout [UUID: CGFloat],
                       nextValue: () -> [UUID: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Three bouncing dots in a grey capsule — the
/// 思考中 indicator (iuL 2026-12-19 录屏纠正：
/// 灰色胶囊里三个跳动的点，不是转圈）。
private struct TypingDots: View {
    @EnvironmentObject private var theme: DayNightTheme
    @State private var phase = 0

    var body: some View {
        // a-03 量得：胶囊 64×40，点 Ø8.
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(theme.secondaryText)
                    .frame(width: 8, height: 8)
                    .offset(y: phase == index ? -3 : 0)
                    .opacity(phase == index ? 1 : 0.45)
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 16)
        .background(theme.herBubble, in: Capsule())
        .accessibilityLabel("莫栀正在思考")
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 320_000_000)
                withAnimation(.easeInOut(duration: 0.18)) {
                    phase = (phase + 1) % 3
                }
            }
        }
    }
}
