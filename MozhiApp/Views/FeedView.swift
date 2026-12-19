import SwiftUI

/// Shared page header for the replica tabs
/// (iuL 录屏 full-02 / full-03, 0.4.9 量尺）:
/// the same tall top bar as chat (menu button,
/// Ø60 avatar capsule, trailing Ø48 circle),
/// then the page's big title (28pt bold) under
/// it at the left margin.
struct ReplicaPageHeader: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var chatStore: ChatStore
    @EnvironmentObject private var doorState: DoorStateService
    let title: String
    var onOpenDrawer: () -> Void = {}
    var onAvatarTap: () -> Void = {}
    var trailing: AnyView? = nil

    var body: some View {
        VStack(spacing: 0) {
            ReplicaTopBar(onOpenDrawer: onOpenDrawer,
                          onAvatarTap: onAvatarTap) {
                if let trailing {
                    trailing
                }
            }
            HStack {
                Text(title)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(theme.primaryText)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 10)
        }
        .background(theme.background)
    }
}

/// 动态 Feed (0.4.6 replica): prompt capsule on
/// top （编辑 / 知道了）, then her post cards —
/// category small text, body, ♡ / 讨论 / time / ⓘ,
/// ••• to remove. Posts come from the state core
/// (diary, dreams, memories she marked) so the
/// feed is really hers; before the first sync a
/// welcome card explains what will appear here.
struct FeedView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var doorState: DoorStateService
    var onOpenDrawer: () -> Void = {}
    var onDiscuss: (String) -> Void = { _ in }

    @AppStorage("feed.promptDismissed") private var promptDismissed = false
    @AppStorage("feed.prompt") private var prompt =
        "为我打造一个关于我兴趣的动态版块：她记下的事、昨晚的梦、她学到的新接法。"
    @State private var editingPrompt = false
    @State private var promptDraft = ""
    @State private var likedIDs: Set<String> = []
    @State private var hiddenIDs: Set<String> = []
    @State private var infoPost: FeedPost?
    @State private var showFeedSettings = false

    private struct FeedPost: Identifiable {
        let id: String
        let category: String
        let title: String
        let body: String
        /// Big post image (iuL 录屏 full-02: 图在
        /// 正文下方占卡宽）, parsed from the entry
        /// text — a markdown image or a bare image
        /// URL. nil renders no image area.
        let imageURL: URL?
        let date: Date
        let why: String
    }

    private static func makePost(id: String, category: String,
                                 text: String, date: Date,
                                 why: String) -> FeedPost {
        let (imageURL, cleaned) = extractImage(from: text)
        let lines = cleaned.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let title: String
        let body: String
        if let first = lines.first, first.count <= 42, lines.count > 1 {
            title = first
            body = lines.dropFirst().joined(separator: "\n")
        } else {
            title = category
            body = cleaned
        }
        return FeedPost(id: id, category: category, title: title,
                        body: body, imageURL: imageURL,
                        date: date, why: why)
    }

    private static func extractImage(from text: String) -> (URL?, String) {
        // Markdown image: ![alt](url)
        if let open = text.range(of: "]("),
           let close = text.range(of: ")", range: open.upperBound..<text.endIndex) {
            let urlText = String(text[open.upperBound..<close.lowerBound])
            if let url = URL(string: urlText), url.scheme != nil {
                var cleaned = text
                if let bang = cleaned.range(of: "![", options: .backwards,
                                            range: cleaned.startIndex..<open.lowerBound) {
                    cleaned.removeSubrange(bang.lowerBound..<close.upperBound)
                }
                return (url, cleaned.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        // Bare image URL on its own.
        let pattern = #"https?://[^\s）\)】]+\.(?:jpg|jpeg|png|webp|gif)(?:\?[^\s）\)】]*)?"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range, in: text),
           let url = URL(string: String(text[range])) {
            var cleaned = text
            cleaned.removeSubrange(range)
            return (url, cleaned.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return (nil, text)
    }

    var body: some View {
        VStack(spacing: 0) {
            ReplicaPageHeader(
                title: "动态",
                onOpenDrawer: onOpenDrawer,
                trailing: AnyView(
                    CircleIconButton(systemImage: "slider.horizontal.3",
                                     iconSize: 19,
                                     label: "动态设置") {
                        showFeedSettings = true
                    }))
            ScrollView {
                VStack(spacing: 4) {
                    if !promptDismissed {
                        promptCard
                    }
                    if posts.isEmpty {
                        emptyCard
                    } else {
                        ForEach(posts) { post in
                            postCard(post)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .background(theme.background)
        .onAppear { loadFeedState() }
        .alert("编辑动态提示词", isPresented: $editingPrompt) {
            TextField("她按这个给你写动态", text: $promptDraft, axis: .vertical)
            Button("取消", role: .cancel) {}
            Button("好") {
                let trimmed = promptDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { prompt = trimmed }
            }
        }
        .sheet(item: $infoPost) { post in
            infoSheet(post)
        }
        .sheet(isPresented: $showFeedSettings) {
            feedSettingsSheet
        }
    }

    // MARK: - Posts

    private var posts: [FeedPost] {
        var result: [FeedPost] = []
        for entry in doorState.diaryEntries.suffix(8) {
            result.append(Self.makePost(
                id: "diary-\(entry.id)", category: "她的日记",
                text: entry.text, date: entry.date,
                why: "这是她在日记里记下的一段，门同步时带了过来。"))
        }
        for entry in doorState.dreamEntries.suffix(5) {
            result.append(Self.makePost(
                id: "dream-\(entry.id)", category: "昨晚的梦",
                text: entry.text, date: entry.date,
                why: "她每晚写日记并生成梦，这条是最近的梦。"))
        }
        for entry in doorState.memoryEntries.suffix(10) {
            result.append(Self.makePost(
                id: "memory-\(entry.id)", category: "她记下的事",
                text: entry.text, date: entry.date,
                why: "这条进了共享记忆，云端、服务器和手机读的是同一份。"))
        }
        return result
            .filter { !hiddenIDs.contains($0.id) }
            .sorted { $0.date > $1.date }
    }

    /// full-02 量得：提示词是一条高 52 的单行
    /// 胶囊（文字截断），点开编辑；隐藏走
    /// 动态设置.
    private var promptCard: some View {
        Button {
            promptDraft = prompt
            editingPrompt = true
        } label: {
            Text(prompt)
                .font(.system(size: 16))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 52)
                .background(theme.surface, in: Capsule())
                .overlay(Capsule().stroke(theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("编辑动态提示词")
    }

    private var emptyCard: some View {
        VStack(spacing: 8) {
            MozhiAvatar(size: 52, animated: true)
            Text("这里会是她的动态")
                .font(.headline)
                .foregroundStyle(theme.primaryText)
            Text("门同步上之后，她的日记、昨晚的梦和记下的事会出现在这里。服务器开着、key 填好了，点状态页的「现在同步状态」就能拉过来。")
                .font(.subheadline)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
            Button("去主聊天找她") {
                onDiscuss("动态里还没东西，你最近记下了什么？")
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.border, lineWidth: 1))
    }

    /// full-02 量得：帖子不是卡片，是贴背景
    /// 的平排版——分类小字 13、标题 18 粗、
    /// 正文 17、图高 169 圆角 16、动作行
    /// ♡24 / 讨论 15 / 时间+ⓘ 靠右，帖间
    /// 发丝线分隔.
    private func postCard(_ post: FeedPost) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(post.category)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.secondaryText)
                    Text(post.title)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(theme.primaryText)
                }
                Spacer()
                Menu {
                    Button(role: .destructive) {
                        hiddenIDs.insert(post.id)
                        saveFeedState()
                    } label: {
                        Label("删除这帖", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(theme.secondaryText)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("帖子选项")
            }
            Text(post.body)
                .font(.system(size: 17))
                .lineSpacing(4)
                .foregroundStyle(theme.primaryText)
                .textSelection(.enabled)
            if let imageURL = post.imageURL {
                AsyncImage(url: imageURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    case .failure:
                        ZStack {
                            theme.tabSelected
                            Image(systemName: "photo")
                                .foregroundStyle(theme.secondaryText)
                        }
                    default:
                        ZStack {
                            theme.tabSelected
                            ProgressView()
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 169)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            HStack(spacing: 18) {
                Button {
                    toggleLike(post.id)
                } label: {
                    Image(systemName: likedIDs.contains(post.id)
                          ? "heart.fill" : "heart")
                        .font(.system(size: 24))
                        .foregroundStyle(likedIDs.contains(post.id)
                                         ? .red : theme.secondaryText)
                }
                .accessibilityLabel(likedIDs.contains(post.id) ? "取消喜欢" : "喜欢")
                Button {
                    onDiscuss("聊聊这条动态：「\(String(post.body.prefix(40)))」")
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "bubble.left")
                            .font(.system(size: 20))
                        Text("讨论").font(.system(size: 15))
                    }
                    .foregroundStyle(theme.secondaryText)
                }
                Spacer()
                Text(relativeTime(post.date))
                    .font(.system(size: 14))
                    .foregroundStyle(theme.secondaryText)
                Button {
                    infoPost = post
                } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 20))
                        .foregroundStyle(theme.secondaryText)
                }
                .accessibilityLabel("为什么写这帖")
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) {
            Divider().overlay(theme.border)
        }
    }

    private func infoSheet(_ post: FeedPost) -> some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("为什么写这帖")
                    .font(.headline)
                    .foregroundStyle(theme.primaryText)
                Text(post.why)
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryText)
                Text("动态提示词：\(prompt)")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(theme.background)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { infoPost = nil }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var feedSettingsSheet: some View {
        NavigationStack {
            Form {
                Section("动态提示词") {
                    Text(prompt)
                        .font(.subheadline)
                    Button("编辑提示词") {
                        promptDraft = prompt
                        showFeedSettings = false
                        editingPrompt = true
                    }
                    Button(promptDismissed ? "重新显示提示卡" : "隐藏提示卡") {
                        promptDismissed.toggle()
                    }
                }
                Section("已删除的帖子") {
                    Text(hiddenIDs.isEmpty ? "没有删过帖子"
                         : "已隐藏 \(hiddenIDs.count) 帖")
                        .foregroundStyle(theme.secondaryText)
                    if !hiddenIDs.isEmpty {
                        Button("恢复全部") {
                            hiddenIDs = []
                            saveFeedState()
                        }
                    }
                }
            }
            .navigationTitle("动态设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showFeedSettings = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - State

    private func toggleLike(_ id: String) {
        if likedIDs.contains(id) {
            likedIDs.remove(id)
        } else {
            likedIDs.insert(id)
        }
        saveFeedState()
    }

    private func loadFeedState() {
        let defaults = UserDefaults.standard
        likedIDs = Set(defaults.stringArray(forKey: "feed.liked") ?? [])
        hiddenIDs = Set(defaults.stringArray(forKey: "feed.hidden") ?? [])
    }

    private func saveFeedState() {
        let defaults = UserDefaults.standard
        defaults.set(Array(likedIDs), forKey: "feed.liked")
        defaults.set(Array(hiddenIDs), forKey: "feed.hidden")
    }

    private func relativeTime(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) { return "昨天" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}
