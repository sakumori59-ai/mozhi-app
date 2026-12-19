import SwiftUI
import UIKit
import AVFoundation

/// One chat row (0.4.6 replica): her messages are
/// grey bubbles, left-aligned and wide; his are
/// blue bubbles on the right (iuL 录屏）. Long-press
/// opens the reaction tray （👍❤️😂😮😢🙏🔥 + 更多）
/// plus 回复/复制/选择/分享 (his own messages add a
/// red 删除； hers keep 朗读/重新生成）. Reactions
/// hang under the bubble with a small avatar badge.
/// Swipe right quotes the message into the draft.
/// Images take ~65% of the screen width, never the
/// full screen (iuL 04:14 强调）. System notices are
/// small centered lines.
struct MessageRow: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var creationTools: CreationTools
    @EnvironmentObject private var songLibrary: SongLibrary
    @EnvironmentObject private var chatStore: ChatStore
    @EnvironmentObject private var speechOutput: SpeechOutputService
    @ObservedObject private var reactionStore = ReactionStore.shared
    let message: ChatMessage
    /// Time labels merge within the same minute
    /// (usage-logic round): ChatView passes false
    /// when the previous message shares the minute.

    /// Fired after 复制 so ChatView can toast
    /// 「已复制到剪贴板」(iuL 录屏）.
    var onCopied: () -> Void = {}

    @State private var showFile = false
    @State private var showGif = false
    @State private var showImageViewer = false
    @State private var showMoreReactions = false
    @State private var showSelectText = false
    @State private var swipeOffset: CGFloat = 0
    /// Long-press floating tray + menu card
    /// (iuL 录屏：悬浮横排托盘，菜单在托盘下方）.
    @State private var showActionOverlay = false
    /// Option-card selection, persisted per message.
    @State private var selectedOption: String?
    /// Bubble appear animation (0.4.5, iuL 录屏纠正）:
    /// messages scale/fade in instead of popping.
    /// Rows recycled by the lazy stack start visible
    /// only when the message is older than a few
    /// seconds, so scrolling history never replays
    /// the animation.
    @State private var appeared = false

    private var isFreshMessage: Bool {
        Date().timeIntervalSince(message.createdAt) < 3
    }

    private var reactions: ReactionStore.MessageReactions {
        reactionStore.reactions(for: message.id)
    }

    var body: some View {
        switch message.role {
        case .mozhi: herRow
        case .iuL: hisRow
        case .system:
            Text(message.text)
                .font(.footnote)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.vertical, 6)
        }
    }

    // MARK: - Her row (grey bubble, left, wide)

    private var herRow: some View {
        VStack(spacing: 2) {
            // full-16 量得：气泡贴左缘 16pt，
            // 旁边没有头像；最大宽 344.
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    bubbleWithReactions(displayText, fill: theme.herBubble)
                    optionsCard
                    if message.isUnfinished {
                        // Generation stopped mid-reply
                        // (0.4.1): the partial text
                        // stays, 接着说 resumes it.
                        HStack(spacing: 10) {
                            Text("未说完")
                                .font(.caption)
                                .foregroundStyle(theme.secondaryText)
                            Button("接着说") {
                                chatStore.continueUnfinished(messageID: message.id)
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.museBlue)
                            .disabled(chatStore.isGenerating)
                        }
                    }
                    if let imagePath = message.imagePath {
                        drawnImage(path: imagePath)
                    }
                    if let filePath = message.filePath {
                        fileCard(path: filePath)
                    }
                    if let audioPath = message.audioPath {
                        audioCard(path: audioPath)
                    }
                }
                .frame(maxWidth: 344, alignment: .leading)
                Spacer(minLength: 30)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 5)
            .modifier(AppearAnimation(appeared: $appeared,
                                      isFresh: isFreshMessage,
                                      anchor: .bottomLeading))
            .offset(x: swipeOffset)
            .simultaneousGesture(swipeToReply)
            .simultaneousGesture(longPressActions)
            .overlay(alignment: .trailing) { swipeReplyArrow }
            .overlay(alignment: .topLeading) { actionOverlay(isHer: true) }
            .background {
                if showActionOverlay {
                    Color.black.opacity(0.001)
                        .onTapGesture { dismissOverlay() }
                }
            }
            if let brainNote = message.brainNote {
                // System-class notice: centered small
                // text, never inside her bubble column.
                Text(brainNote)
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
            }
        }
        .sheet(isPresented: $showMoreReactions) { moreReactionsSheet }
        .sheet(isPresented: $showSelectText) { selectTextSheet }
    }

    // MARK: - His row (blue bubble, right)

    private var hisRow: some View {
        HStack {
            Spacer(minLength: 30)
            VStack(alignment: .trailing, spacing: 6) {
                if let imagePath = message.imagePath {
                    drawnImage(path: imagePath)
                }
                bubbleWithReactions(message.text, fill: theme.bubble)
                if let filePath = message.filePath {
                    fileCard(path: filePath)
                }
                if message.isFailed {
                    // Her reply never landed: the
                    // failure sits on his bubble with
                    // a retry, Claude-style.
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.red)
                        Text(chatStore.failedReasons[message.id]
                             ?? "这句没回上")
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(2)
                        Button("重试") {
                            chatStore.retryFailed(messageID: message.id)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.museBlue)
                        .disabled(chatStore.isGenerating)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 3)
        .modifier(AppearAnimation(appeared: $appeared,
                                  isFresh: isFreshMessage,
                                  anchor: .bottomTrailing))
        .offset(x: swipeOffset)
        .simultaneousGesture(swipeToReply)
        .simultaneousGesture(longPressActions)
        .overlay(alignment: .trailing) { swipeReplyArrow }
        .overlay(alignment: .topTrailing) { actionOverlay(isHer: false) }
        .background {
            if showActionOverlay {
                Color.black.opacity(0.001)
                    .onTapGesture { dismissOverlay() }
            }
        }
        .sheet(isPresented: $showMoreReactions) { moreReactionsSheet }
        .sheet(isPresented: $showSelectText) { selectTextSheet }
    }

    // MARK: - Pieces

    /// Bubble metrics (full-16 / full-06 量得）:
    /// font 17, line spacing 5, padding 16×13,
    /// corner radius 24, max width 344.
    private func bubbleText(_ text: String, fill: Color) -> some View {
        messageText(text)
            .font(.system(size: 17))
            .lineSpacing(5)
            .foregroundStyle(message.role == .iuL
                             ? theme.bubbleText : theme.primaryText)
            .textSelection(.enabled)
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(fill, in: RoundedRectangle(cornerRadius: 24))
    }

    /// Bubble with reaction badges overlapping
    /// its bottom-right corner (full-16 量得：
    /// Ø32 蓝圆挂在气泡右下角，带小头像角标）.
    private func bubbleWithReactions(_ text: String, fill: Color) -> some View {
        bubbleText(text, fill: fill)
            .overlay(alignment: .bottomTrailing) {
                if !reactions.isEmpty {
                    HStack(spacing: -8) {
                        if let emoji = reactions.mozhi {
                            reactionBadge(emoji: emoji, badge: .mozhi)
                        }
                        if let emoji = reactions.iuL {
                            reactionBadge(emoji: emoji, badge: .iuL)
                        }
                    }
                    .offset(x: 8, y: 12)
                }
            }
            .padding(.bottom, reactions.isEmpty ? 0 : 10)
    }

    private func reactionBadge(emoji: String,
                               badge: ReactionStore.Reactor) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Text(emoji)
                .font(.system(size: 15))
                .frame(width: 30, height: 30)
                .background(theme.museBlue, in: Circle())
                .overlay(Circle().stroke(theme.background, lineWidth: 2))
            if badge == .mozhi {
                MozhiAvatar(size: 14)
                    .overlay(Circle().stroke(theme.background, lineWidth: 1.5))
                    .offset(x: 3, y: 3)
            } else {
                Text("你")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 14, height: 14)
                    .background(theme.accent, in: Circle())
                    .overlay(Circle().stroke(theme.background, lineWidth: 1.5))
                    .offset(x: 3, y: 3)
            }
        }
        .onTapGesture {
            if badge == .iuL {
                reactionStore.toggleReaction(emoji, by: .iuL, on: message.id)
            }
        }
    }

    /// Swipe LEFT past the threshold quotes the
    /// message into the draft (iuL 录屏：左滑
    /// 回复）; the reply arrow reveals at the
    /// trailing edge as the bubble slides.
    private var swipeToReply: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                let dx = value.translation.width
                if dx < 0, abs(value.translation.height) < 40 {
                    swipeOffset = max(dx * 0.5, -44)
                }
            }
            .onEnded { value in
                if value.translation.width < -70 {
                    quoteIntoDraft()
                }
                withAnimation(.easeOut(duration: 0.18)) { swipeOffset = 0 }
            }
    }

    private var longPressActions: some Gesture {
        LongPressGesture(minimumDuration: 0.35)
            .onEnded { _ in
                withAnimation(.easeOut(duration: 0.18)) {
                    showActionOverlay = true
                }
            }
    }

    /// Reply arrow revealed by the left swipe.
    @ViewBuilder
    private var swipeReplyArrow: some View {
        if swipeOffset < -4 {
            Image(systemName: "arrowshape.turn.up.left.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(theme.museBlue, in: Circle())
                .opacity(min(1, Double(-swipeOffset) / 30))
                .padding(.trailing, 4)
        }
    }

    private func quoteIntoDraft() {
        guard let conversationID = chatStore.currentConversationID else { return }
        let quote = String(message.text.prefix(60))
        let existing = chatStore.draft(for: conversationID)
        let prefix = "「\(quote)」\n"
        chatStore.setDraft(existing.hasPrefix(prefix) ? existing : prefix + existing,
                           for: conversationID)
    }

    // MARK: - Long-press floating tray + menu

    /// Floating horizontal reaction tray above the
    /// bubble with the action card under it
    /// (iuL 录屏形态：托盘横排悬浮，菜单竖排在
    /// 托盘下方）. Tap outside dismisses.
    @ViewBuilder
    private func actionOverlay(isHer: Bool) -> some View {
        if showActionOverlay {
            VStack(alignment: isHer ? .leading : .trailing, spacing: 8) {
                reactionTray
                actionCard(isHer: isHer)
            }
            .offset(y: -64)
            .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .bottom)))
            .zIndex(5)
        }
    }

    private var reactionTray: some View {
        HStack(spacing: 2) {
            ForEach(ReactionStore.trayEmojis, id: \.self) { emoji in
                Button {
                    reactionStore.toggleReaction(emoji, by: .iuL, on: message.id)
                    dismissOverlay()
                } label: {
                    Text(emoji)
                        .font(.system(size: 21))
                        .frame(width: 34, height: 34)
                        .background(reactions.iuL == emoji
                                    ? theme.tabSelected : Color.clear,
                                    in: Circle())
                }
                .buttonStyle(.plain)
            }
            Button {
                dismissOverlay()
                showMoreReactions = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 34, height: 34)
                    .background(theme.surface, in: Circle())
                    .overlay(Circle().stroke(theme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更多表情")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(theme.surface, in: Capsule())
        .overlay(Capsule().stroke(theme.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
    }

    private func actionCard(isHer: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            actionRow("回复", icon: "arrowshape.turn.up.left") {
                quoteIntoDraft()
            }
            actionRow("复制", icon: "doc.on.doc") {
                UIPasteboard.general.string = displayText
                onCopied()
            }
            actionRow("选择", icon: "text.cursor") {
                showSelectText = true
            }
            ShareLink(item: displayText) {
                actionLabel("分享", icon: "square.and.arrow.up")
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded { dismissOverlay() })
            if isHer {
                Divider().overlay(theme.border)
                actionRow("朗读这条", icon: "speaker.wave.2") {
                    speechOutput.speak(displayText, force: true)
                }
                actionRow("重新生成", icon: "arrow.clockwise") {
                    chatStore.regenerate(messageID: message.id)
                }
            } else {
                Divider().overlay(theme.border)
                Button(role: .destructive) {
                    dismissOverlay()
                    chatStore.deleteMessage(message.id)
                } label: {
                    actionLabel("删除", icon: "trash", destructive: true)
                }
                .buttonStyle(.plain)
                .disabled(chatStore.isGenerating)
            }
        }
        .frame(width: 190)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
    }

    private func actionRow(_ title: String, icon: String,
                           action: @escaping () -> Void) -> some View {
        Button {
            dismissOverlay()
            action()
        } label: {
            actionLabel(title, icon: icon)
        }
        .buttonStyle(.plain)
    }

    private func actionLabel(_ title: String, icon: String,
                             destructive: Bool = false) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(destructive ? .red : theme.primaryText)
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(destructive ? .red : theme.secondaryText)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    private func dismissOverlay() {
        withAnimation(.easeIn(duration: 0.15)) {
            showActionOverlay = false
        }
    }

    // MARK: - Option card （选项卡）

    /// Options from the message field, or parsed
    /// from the inline marker the server may emit:
    /// `[[选项: A|B|C]]` (also `[[options: ...]]`).
    private var parsedOptions: [String] {
        if let options = message.options, !options.isEmpty {
            return options
        }
        let text = message.text
        for marker in ["[[选项:", "[[options:"] {
            guard let start = text.range(of: marker),
                  let end = text.range(of: "]]", range: start.upperBound..<text.endIndex)
            else { continue }
            let inner = text[start.upperBound..<end.lowerBound]
            let parts = inner.split(separator: "|")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if !parts.isEmpty { return parts }
        }
        return []
    }

    /// Bubble text with the option marker stripped.
    private var displayText: String {
        var text = message.text
        for marker in ["[[选项:", "[[options:"] {
            if let start = text.range(of: marker),
               let end = text.range(of: "]]", range: start.upperBound..<text.endIndex) {
                text.removeSubrange(start.lowerBound..<end.upperBound)
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Dashed option card (iuL 录屏：虚线框选项，
    /// 选中打双勾 ✓✓). Tapping sends the choice
    /// as his message; the card keeps the double
    /// check afterwards.
    @ViewBuilder
    private var optionsCard: some View {
        let options = parsedOptions
        if !options.isEmpty {
            VStack(spacing: 8) {
                ForEach(options, id: \.self) { option in
                    let selected = currentSelection == option
                    Button {
                        guard currentSelection == nil else { return }
                        saveSelection(option)
                        chatStore.send(option)
                    } label: {
                        HStack(spacing: 8) {
                            Text(option)
                                .font(.subheadline.weight(selected ? .semibold : .regular))
                                .foregroundStyle(theme.primaryText)
                                .multilineTextAlignment(.leading)
                            Spacer()
                            if selected {
                                Text("✓✓")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(theme.museBlue)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(selected ? theme.tabSelected : theme.surface,
                                    in: RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(theme.museBlue.opacity(selected ? 0.9 : 0.55),
                                        style: StrokeStyle(lineWidth: 1.2,
                                                           dash: [5, 4])))
                    }
                    .buttonStyle(.plain)
                    .disabled(currentSelection != nil)
                }
            }
            .frame(maxWidth: 300, alignment: .leading)
            .onAppear { selectedOption = loadSelection() }
        }
    }

    private var currentSelection: String? {
        selectedOption ?? loadSelection()
    }

    private func loadSelection() -> String? {
        let map = UserDefaults.standard.dictionary(
            forKey: "chat.optionSelections") as? [String: String]
        return map?[message.id.uuidString]
    }

    private func saveSelection(_ option: String) {
        selectedOption = option
        var map = UserDefaults.standard.dictionary(
            forKey: "chat.optionSelections") as? [String: String] ?? [:]
        map[message.id.uuidString] = option
        UserDefaults.standard.set(map, forKey: "chat.optionSelections")
    }

    private var moreReactionsSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 52))],
                          spacing: 10) {
                    ForEach(ReactionStore.moreEmojis, id: \.self) { emoji in
                        Button {
                            reactionStore.toggleReaction(emoji, by: .iuL,
                                                         on: message.id)
                            showMoreReactions = false
                        } label: {
                            Text(emoji)
                                .font(.system(size: 28))
                                .frame(width: 52, height: 52)
                                .background(reactions.iuL == emoji
                                            ? theme.tabSelected : theme.surface,
                                            in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                .padding(16)
            }
            .background(theme.background)
            .navigationTitle("选个表情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("取消") { showMoreReactions = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var selectTextSheet: some View {
        NavigationStack {
            ScrollView {
                Text(message.text)
                    .font(.body)
                    .foregroundStyle(theme.primaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            .background(theme.background)
            .navigationTitle("选择文字")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showSelectText = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Text with links

    /// Her text with tappable links when it carries
    /// sources (search citations): bare URLs become
    /// links that ChatView routes into the 小电脑.
    @ViewBuilder
    private func messageText(_ text: String) -> some View {
        if text.contains("http://") || text.contains("https://") {
            Text(linkified(text))
        } else {
            Text(text)
        }
    }

    private func linkified(_ text: String) -> AttributedString {
        let mutable = NSMutableAttributedString(string: text)
        let pattern = #"https?://[^\s）\)】]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return AttributedString(text)
        }
        let nsText = text as NSString
        for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            let urlString = nsText.substring(with: match.range)
            guard let url = URL(string: urlString) else { continue }
            mutable.addAttribute(.link, value: url, range: match.range)
        }
        return AttributedString(mutable)
    }

    // MARK: - Media cards

    /// Chat media width: ~65% of the screen, aligned
    /// to the sender's side, rounded — never full
    /// screen in chat (iuL 04:14 强调）; tap opens
    /// the full-screen viewer.
    private var mediaWidth: CGFloat {
        UIScreen.main.bounds.width * 0.65
    }

    @ViewBuilder
    private func drawnImage(path: String) -> some View {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(path)
        // GIFs need frame decoding to animate; stills load directly.
        let uiImage = path.lowercased().hasSuffix(".gif")
            ? GifMaker.animatedImage(at: url)
            : UIImage(contentsOfFile: url.path)
        if let uiImage {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: mediaWidth)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .onTapGesture { showImageViewer = true }
                .contextMenu {
                    Button {
                        showGif = true
                    } label: {
                        Label("做成 GIF", systemImage: "photo.stack")
                    }
                    Button {
                        UIImageWriteToSavedPhotosAlbum(uiImage, nil, nil, nil)
                    } label: {
                        Label("保存到相册", systemImage: "square.and.arrow.down")
                    }
                }
                .sheet(isPresented: $showGif) {
                    GifView(initialImages: [uiImage])
                }
                .fullScreenCover(isPresented: $showImageViewer) {
                    ImageViewerView(image: uiImage)
                }
        }
    }

    @ViewBuilder
    private func fileCard(path: String) -> some View {
        let name = (path as NSString).lastPathComponent
        let ext = (name as NSString).pathExtension.uppercased()
        let isVideo = ["MP4", "MOV", "M4V"].contains(ext)
        Button {
            showFile = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isVideo ? "play.rectangle.fill" : "doc.text.fill")
                    .foregroundStyle(theme.museBlue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)
                    Text(fileSubtitle(path: path, ext: ext))
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
            .padding(12)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: mediaWidth)
        .sheet(isPresented: $showFile) {
            if let file = creationTools.file(forRelativePath: path) {
                FilePreviewView(file: file)
            } else {
                Text("这个文件找不到了（可能被删了）。")
                    .padding()
            }
        }
    }

    /// Muse file-card subtitle: 「MD · 6 KB」.
    private func fileSubtitle(path: String, ext: String) -> String {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(path)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(size),
                                                 countStyle: .file)
        return ext.isEmpty ? sizeText : "\(ext) · \(sizeText)"
    }

    /// Voice bar (full-06 量得）: 338×66, radius
    /// 24, plain play triangle, waveform, duration
    /// at the right — no title, no share icon
    /// (share lives in the long-press menu).
    @ViewBuilder
    private func audioCard(path: String) -> some View {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(path)
        let song = Song(name: url.lastPathComponent, url: url)
        let isCurrent = songLibrary.currentSong == song
        HStack(spacing: 12) {
            Button {
                if isCurrent, songLibrary.isPlaying {
                    songLibrary.pause()
                } else {
                    songLibrary.play(song)
                }
            } label: {
                Image(systemName: isCurrent && songLibrary.isPlaying
                      ? "pause.fill" : "play.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(theme.primaryText)
                    .frame(width: 28, height: 28)
            }
            .accessibilityLabel(isCurrent && songLibrary.isPlaying ? "暂停" : "播放")
            WaveformBars(progress: isCurrent ? songLibrary.progress : 0,
                         tint: theme.primaryText,
                         dim: theme.secondaryText.opacity(0.55))
            Text(isCurrent ? songLibrary.currentTimeText
                 : Self.durationText(for: url))
                .font(.system(size: 15))
                .foregroundStyle(theme.secondaryText)
                .monospacedDigit()
        }
        .padding(.horizontal, 18)
        .frame(width: 338, height: 66)
        .background(theme.herBubble, in: RoundedRectangle(cornerRadius: 24))
        .accessibilityLabel("语音：\(song.title)")
    }

    private static func durationText(for url: URL) -> String {
        let seconds = CMTimeGetSeconds(AVURLAsset(url: url).duration)
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Deterministic waveform bars for voice rows:
/// heights derive from the bar index so the shape
/// is stable across re-renders.
private struct WaveformBars: View {
    var progress: Double
    var tint: Color
    var dim: Color

    var body: some View {
        // full-06 量得：波形区高 29，条宽 3.
        HStack(spacing: 2.5) {
            ForEach(0..<36, id: \.self) { index in
                Capsule()
                    .fill(Double(index) / 36.0 <= progress ? tint : dim)
                    .frame(width: 3, height: height(for: index))
            }
        }
        .frame(height: 29, alignment: .center)
    }

    private func height(for index: Int) -> CGFloat {
        let pattern: [CGFloat] = [6, 12, 20, 26, 14, 22, 10, 18, 24, 8, 16, 21]
        return pattern[index % pattern.count]
    }
}

/// Bubble appear animation (0.4.5): scale/fade in
/// from the sender's side; old messages appear
/// instantly so history scrolling never replays it.
private struct AppearAnimation: ViewModifier {
    @Binding var appeared: Bool
    let isFresh: Bool
    let anchor: UnitPoint

    func body(content: Content) -> some View {
        content
            .opacity(appeared ? 1 : 0)
            .scaleEffect(appeared ? 1 : 0.94, anchor: anchor)
            .onAppear {
                if isFresh {
                    withAnimation(.easeOut(duration: 0.22)) {
                        appeared = true
                    }
                } else {
                    appeared = true
                }
            }
    }
}
