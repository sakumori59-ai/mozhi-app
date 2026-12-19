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
    @Binding var showBrowserPage: Bool
    /// URL a tapped search/citation link asks the browser to open.
    @Binding var browserInitialURL: String?

    @State private var showSearch = false
    @State private var showStatus = false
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
                            if showsDateDivider(at: index) {
                                dateDivider(for: message.createdAt)
                            }
                            MessageRow(message: message,
                                       showsTime: showsTime(at: index))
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
                    Button {
                        scrollToBottom(proxy)
                    } label: {
                        Label("回到底部", systemImage: "arrow.down.circle.fill")
                            .font(.footnote.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(theme.surface, in: Capsule())
                            .overlay(Capsule().stroke(theme.border, lineWidth: 1))
                    }
                    .foregroundStyle(theme.accent)
                    .padding(.bottom, 10)
                    .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                Divider().overlay(theme.border)
                ComposerView(draft: draftBinding,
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
        .toolbar {
            // Muse-style top bar: back (system) +
            // small avatar and the conversation title.
            // Files live in 创作， read-aloud in
            // Settings and her messages' long-press.
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    // 0.4.4: tapping her avatar opens
                    // the status page.
                    Button {
                        showStatus = true
                    } label: {
                        MozhiAvatar(size: 26)
                    }
                    .accessibilityLabel("看莫栀的状态")
                    VStack(alignment: .leading, spacing: 0) {
                        Text(chatStore.conversations
                            .first { $0.id == conversationID }?.title ?? "莫栀")
                            .font(.headline)
                            .lineLimit(1)
                        // Status line (0.4.5): body/door/
                        // server only, never mood.
                        Text(doorState.statusLineText)
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(1)
                    }
                }
            }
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
            StatusView()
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

    private func showsDateDivider(at index: Int) -> Bool {
        let messages = visibleMessages
        guard index < messages.count else { return false }
        if index == 0 { return true }
        return !Calendar.current.isDate(messages[index].createdAt,
                                        inSameDayAs: messages[index - 1].createdAt)
    }

    private func showsTime(at index: Int) -> Bool {
        let messages = visibleMessages
        guard index < messages.count else { return true }
        if index == 0 { return true }
        let minute: (Date) -> Int = {
            Int($0.timeIntervalSince1970 / 60)
        }
        return minute(messages[index].createdAt)
            != minute(messages[index - 1].createdAt)
    }

    private func dateDivider(for date: Date) -> some View {
        let calendar = Calendar.current
        let label: String
        if calendar.isDateInToday(date) {
            label = "今天"
        } else if calendar.isDateInYesterday(date) {
            label = "昨天"
        } else {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "M月d日 EEEE"
            label = formatter.string(from: date)
        }
        return Text(label)
            .font(.caption2.weight(.medium))
            .foregroundStyle(theme.secondaryText)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(theme.surface, in: Capsule())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
    }

    // MARK: - Generating indicator

    /// Streaming display: before the first visible
    /// token, the 正在输入 indicator; once spoken
    /// text starts forming, her partial words stream
    /// in. Think content is never shown.
    @ViewBuilder
    private var generatingRow: some View {
        if chatStore.streamingText.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                MozhiAvatar(size: 28)
                TypingDots()
                    .padding(.top, 8)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        } else {
            HStack(alignment: .top, spacing: 8) {
                MozhiAvatar(size: 28)
                Text(chatStore.streamingText)
                    .font(.body)
                    .foregroundStyle(theme.primaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
    }

    private func statusRow(text: String) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(.footnote)
                .foregroundStyle(theme.secondaryText)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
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
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(theme.secondaryText)
                    .frame(width: 7, height: 7)
                    .offset(y: phase == index ? -3 : 0)
                    .opacity(phase == index ? 1 : 0.45)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(theme.surface, in: Capsule())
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
