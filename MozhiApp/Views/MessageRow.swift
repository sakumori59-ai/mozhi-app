import SwiftUI
import UIKit

/// Her messages render un-bubbled (plain text, full width, left);
/// his render as right-side bubbles. Same reading rhythm as the
/// PC app. Drawn images and created files render as cards under
/// her text. System notices are small centered lines.
struct MessageRow: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var creationTools: CreationTools
    @EnvironmentObject private var songLibrary: SongLibrary
    @EnvironmentObject private var chatStore: ChatStore
    @EnvironmentObject private var speechOutput: SpeechOutputService
    let message: ChatMessage
    /// Time labels merge within the same minute
    /// (usage-logic round): ChatView passes false
    /// when the previous message shares the minute.
    var showsTime: Bool = true

    @State private var showFile = false
    @State private var showGif = false
    @State private var showImageViewer = false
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

    var body: some View {
        switch message.role {
        case .mozhi:
            VStack(spacing: 2) {
            HStack(alignment: .top, spacing: 8) {
                MozhiAvatar(size: 28)
                VStack(alignment: .leading, spacing: 8) {
                messageText(message.text)
                    .font(.body)
                    .foregroundStyle(theme.primaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if showsTime {
                    Text(message.createdAt.formatted(
                        date: .omitted, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryText)
                }
                if message.isUnfinished {
                    // Generation stopped mid-reply (0.4.1):
                    // the partial text stays, and 接着说
                    // resumes from its tail.
                    HStack(spacing: 10) {
                        Text("未说完")
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                        Button("接着说") {
                            chatStore.continueUnfinished(messageID: message.id)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.accent)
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
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .opacity(appeared ? 1 : 0)
            .scaleEffect(appeared ? 1 : 0.94, anchor: .bottomLeading)
            .onAppear {
                if isFreshMessage {
                    withAnimation(.easeOut(duration: 0.22)) {
                        appeared = true
                    }
                } else {
                    appeared = true
                }
            }
            .contextMenu {
                Button {
                    UIPasteboard.general.string = message.text
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                }
                Button {
                    // Explicit tap reads this one aloud
                    // even when auto-read is off (0.4.3:
                    // the speaker key left the chat bar).
                    speechOutput.speak(message.text, force: true)
                } label: {
                    Label("朗读这条", systemImage: "speaker.wave.2")
                }
                Button {
                    chatStore.regenerate(messageID: message.id)
                } label: {
                    Label("重新生成", systemImage: "arrow.clockwise")
                }
                .disabled(chatStore.isGenerating)
                Button(role: .destructive) {
                    chatStore.deleteMessage(message.id)
                } label: {
                    Label("删除这条", systemImage: "trash")
                }
                .disabled(chatStore.isGenerating)
            }
            if let brainNote = message.brainNote {
                // System-class notice (usage-logic
                // round): centered small text, never
                // inside her bubble column.
                Text(brainNote)
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
            }
            }

        case .iuL:
            HStack {
                Spacer(minLength: 56)
                VStack(alignment: .trailing, spacing: 6) {
                    if let imagePath = message.imagePath {
                        drawnImage(path: imagePath)
                    }
                    Text(message.text)
                        .font(.body)
                        .foregroundStyle(theme.primaryText)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(theme.bubble, in: RoundedRectangle(cornerRadius: 16))
                    if let filePath = message.filePath {
                        fileCard(path: filePath)
                    }
                    if showsTime {
                        Text(message.createdAt.formatted(
                            date: .omitted, time: .shortened))
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryText)
                    }
                    if message.isFailed {
                        // Her reply never landed
                        // (usage-logic round): the
                        // failure sits on his bubble
                        // with a retry, Claude-style.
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
                            .foregroundStyle(theme.accent)
                            .disabled(chatStore.isGenerating)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 3)
            .opacity(appeared ? 1 : 0)
            .scaleEffect(appeared ? 1 : 0.94, anchor: .bottomTrailing)
            .onAppear {
                if isFreshMessage {
                    withAnimation(.easeOut(duration: 0.22)) {
                        appeared = true
                    }
                } else {
                    appeared = true
                }
            }
            .contextMenu {
                Button {
                    UIPasteboard.general.string = message.text
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                }
                Button(role: .destructive) {
                    chatStore.deleteMessage(message.id)
                } label: {
                    Label("删除这条", systemImage: "trash")
                }
                .disabled(chatStore.isGenerating)
            }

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

    /// Her text with tappable links when it carries sources
    /// (search citations): bare URLs become links that ChatView
    /// routes into the 小电脑 browser.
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
                .frame(maxWidth: 280)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .onTapGesture { showImageViewer = true }
                .contextMenu {
                    Button {
                        showGif = true
                    } label: {
                        Label("做成 GIF", systemImage: "photo.stack")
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
        Button {
            showFile = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "doc.text.fill")
                    .foregroundStyle(theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.primaryText)
                    Text("点开预览 · 可勾选清单 · 可分享导出")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
            .padding(12)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 320)
        .sheet(isPresented: $showFile) {
            if let file = creationTools.file(forRelativePath: path) {
                FilePreviewView(file: file)
            } else {
                Text("这个文件找不到了（可能被删了）。")
                    .padding()
            }
        }
    }

    /// A cover she sang: play/pause + share, in chat.
    @ViewBuilder
    private func audioCard(path: String) -> some View {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(path)
        let song = Song(name: url.lastPathComponent, url: url)
        let isCurrent = songLibrary.currentSong == song
        HStack(spacing: 10) {
            Button {
                if isCurrent, songLibrary.isPlaying {
                    songLibrary.pause()
                } else {
                    songLibrary.play(song)
                }
            } label: {
                Image(systemName: isCurrent && songLibrary.isPlaying
                      ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(theme.accent)
            }
            .accessibilityLabel(isCurrent && songLibrary.isPlaying ? "暂停" : "播放翻唱")
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.primaryText)
                Text(isCurrent ? songLibrary.currentTimeText : "她翻唱的 · 点开听")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
            Spacer()
            ShareLink(item: url) {
                Image(systemName: "square.and.arrow.up")
                    .foregroundStyle(theme.accent)
            }
            .accessibilityLabel("分享翻唱")
        }
        .padding(12)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.border, lineWidth: 1))
        .frame(maxWidth: 320)
    }
}
