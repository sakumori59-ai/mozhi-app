import SwiftUI
import UIKit
import WebKit

/// SwiftUI shell over BrowserTool's WKWebView.
private struct WebViewRepresentable: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// "小电脑" in-app browser (spec: WKWebView + tool layer, browse
/// and watch video together over iuL's own network). The page is
/// fully usable by iuL directly; the bubble shows what the local
/// 莫栀 can currently read/hear/see through BrowserTool: page
/// text, on-demand video frames, subtitles/danmaku, and safe
/// audio-level state. Engine reactions replace the summary text
/// once BrowserSnapshot.engineContext() is fed to the model.
struct BrowserView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var theme: DayNightTheme

    @StateObject private var tool = BrowserTool()
    @State private var addressText = ""
    @FocusState private var addressFieldFocused: Bool

    @State private var bubbleVisible = true
    @State private var bubbleExpanded = true
    @State private var bubbleText = "陪你刷呢。点「看看这页」我读文字，点「看看画面」我截当前视频帧。"
    @State private var readingPage = false

    @State private var capturedFrame: UIImage?
    @State private var frameStatusText = "还没看画面"
    @State private var captionSummary = "暂未抓到字幕/弹幕"
    @State private var audioSummary = "声音状态未测"
    @State private var autoCaptionUpdates = true
    @State private var capturingFrame = false
    @State private var showFramePreview = false
    @State private var transcriptText: String?
    @State private var transcriptStatus = "还没听过这页的声音"
    @State private var autoTranscribe = false

    var body: some View {
        VStack(spacing: 0) {
            addressBar
            if tool.isLoading || tool.estimatedProgress > 0 {
                ProgressView(value: tool.estimatedProgress)
                    .progressViewStyle(.linear)
                    .tint(theme.accent)
            }
            ZStack(alignment: .bottomTrailing) {
                WebViewRepresentable(webView: tool.webView)
                if bubbleVisible {
                    companionBubble
                        .padding(.trailing, 12)
                        .padding(.bottom, 12)
                }
            }
            navigationBar
        }
        .background(theme.background)
        .onAppear {
            if tool.urlString.isEmpty {
                tool.loadAddress("https://www.bing.com")
            }
        }
        .onChange(of: tool.urlString) { _, newValue in
            if !addressFieldFocused {
                addressText = newValue
            }
        }
        .task(id: autoCaptionUpdates && bubbleVisible) {
            guard autoCaptionUpdates && bubbleVisible else { return }
            await refreshMediaSummary()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                if Task.isCancelled { break }
                let status = await tool.mediaStatus()
                if status.isPlaying {
                    await refreshCaptionsAndAudio()
                }
            }
        }
        .task(id: autoTranscribe && bubbleVisible) {
            guard autoTranscribe && bubbleVisible else { return }
            while !Task.isCancelled {
                let status = await tool.mediaStatus()
                if status.isPlaying && !tool.isTranscribing {
                    await runTranscribe()
                }
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .fullScreenCover(isPresented: $showFramePreview) {
            framePreview
        }
        .confirmationDialog(
            "她想点「\(tool.pendingClickText ?? "")」",
            isPresented: clickConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("点它") { tool.resolvePendingClick(approved: true) }
            Button("算了", role: .cancel) { tool.resolvePendingClick(approved: false) }
        } message: {
            Text("点击会改变页面状态，要你点头才行。")
        }
    }

    // MARK: - Bars

    private var addressBar: some View {
        HStack(spacing: 8) {
            TextField("网址或搜点什么", text: $addressText)
                .focused($addressFieldFocused)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit {
                    tool.loadAddress(addressText)
                    addressFieldFocused = false
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(theme.surface, in: Capsule())
                .overlay(Capsule().stroke(theme.border, lineWidth: 1))

            Button {
                tool.loadAddress(addressText)
                addressFieldFocused = false
            } label: {
                Image(systemName: "arrow.right.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(theme.accent)
            }
            .accessibilityLabel("打开")

            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(theme.secondaryText)
            }
            .accessibilityLabel("关掉浏览器")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(theme.background)
    }

    private var navigationBar: some View {
        HStack(spacing: 28) {
            Button { tool.goBack() } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(!tool.canGoBack)
            .accessibilityLabel("后退")

            Button { tool.goForward() } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(!tool.canGoForward)
            .accessibilityLabel("前进")

            Button {
                tool.isLoading ? tool.stopLoading() : tool.reload()
            } label: {
                Image(systemName: tool.isLoading ? "xmark" : "arrow.clockwise")
            }
            .accessibilityLabel(tool.isLoading ? "停止" : "刷新")

            Spacer()

            Button {
                bubbleVisible.toggle()
            } label: {
                Image(systemName: bubbleVisible ? "bubble.left.fill" : "bubble.left")
            }
            .accessibilityLabel(bubbleVisible ? "收起她的话" : "叫她出来")
        }
        .font(.system(size: 18))
        .foregroundStyle(theme.accent)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(theme.background)
    }

    // MARK: - Companion bubble

    private var companionBubble: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("莫栀")
                    .font(.caption.bold())
                    .foregroundStyle(theme.accent)
                Spacer()
                Button {
                    bubbleExpanded.toggle()
                } label: {
                    Image(systemName: bubbleExpanded ? "chevron.down" : "chevron.up")
                        .font(.caption)
                }
                .accessibilityLabel(bubbleExpanded ? "收起" : "展开")
                Button {
                    bubbleVisible = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption)
                }
                .accessibilityLabel("关掉气泡")
            }
            if bubbleExpanded {
                Text(bubbleText)
                    .font(.footnote)
                    .foregroundStyle(theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)

                mediaPanel

                HStack(spacing: 12) {
                    Button {
                        readCurrentPage()
                    } label: {
                        HStack(spacing: 4) {
                            if readingPage {
                                ProgressView().controlSize(.mini)
                            }
                            Text("看看这页")
                                .font(.footnote.bold())
                        }
                    }
                    .disabled(readingPage || capturingFrame)

                    Button {
                        captureCurrentFrame()
                    } label: {
                        HStack(spacing: 4) {
                            if capturingFrame {
                                ProgressView().controlSize(.mini)
                            }
                            Text("看看画面")
                                .font(.footnote.bold())
                        }
                    }
                    .disabled(readingPage || capturingFrame)
                }

                HStack(spacing: 12) {
                    Button {
                        Task { await runTranscribe() }
                    } label: {
                        HStack(spacing: 4) {
                            if tool.isTranscribing {
                                ProgressView().controlSize(.mini)
                            }
                            Text(tool.isTranscribing ? "听着呢……" : "听听在说什么")
                                .font(.footnote.bold())
                        }
                    }
                    .disabled(tool.isTranscribing)
                }

                HStack(spacing: 8) {
                    Text("字幕自动跟")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    Toggle("", isOn: $autoCaptionUpdates)
                        .labelsHidden()
                        .controlSize(.small)
                }

                HStack(spacing: 8) {
                    Text("自动听声转写")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    Toggle("", isOn: $autoTranscribe)
                        .labelsHidden()
                        .controlSize(.small)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: 286, alignment: .leading)
        .background(theme.surface.opacity(0.95), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }

    private var mediaPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let capturedFrame {
                Button {
                    showFramePreview = true
                } label: {
                    Image(uiImage: capturedFrame)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 120, height: 68)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption2)
                                .padding(4)
                                .background(.black.opacity(0.45), in: Circle())
                                .foregroundStyle(.white)
                                .padding(4)
                        }
                }
                .accessibilityLabel("看大图")
            }
            Text(frameStatusText)
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
            Text(captionSummary)
                .font(.caption)
                .foregroundStyle(theme.primaryText)
                .lineLimit(5)
                .fixedSize(horizontal: false, vertical: true)
            Text(audioSummary)
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
            Divider()
            Text(transcriptStatus)
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
            if let transcriptText {
                Text(transcriptText)
                    .font(.caption)
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(8)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.background.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
    }

    private var framePreview: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let capturedFrame {
                Image(uiImage: capturedFrame)
                    .resizable()
                    .scaledToFit()
                    .padding()
            } else {
                Text(frameStatusText)
                    .foregroundStyle(.white)
                    .padding()
            }
            Button {
                showFramePreview = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white)
            }
            .padding()
            .accessibilityLabel("关掉大图")
        }
    }

    /// Placeholder reaction path: reads the page through the tool
    /// layer and shows what she can see. Once the real engine is
    /// wired, this snapshot goes to the model and her reply lands
    /// in the same bubble.
    private func readCurrentPage() {
        readingPage = true
        Task {
            let snapshot = await tool.extractSnapshot()
            let preview = snapshot.text
                .replacingOccurrences(of: "\n", with: " ")
                .prefix(120)
            captionSummary = Self.captionSummaryText(
                subtitles: snapshot.captions, danmaku: snapshot.danmaku)
            audioSummary = Self.audioSummaryText(
                state: snapshot.audioState, level: snapshot.audioLevel, note: snapshot.audioNote)
            bubbleText = "这页叫「\(snapshot.title)」。我能看到 \(snapshot.links.count) 个链接、\(snapshot.imageAlts.count) 张带说明的图。开头是：\(preview)……"
            readingPage = false
        }
    }

    /// On-demand frame capture. Frames are never grabbed by the
    /// 15-second loop; only this button spends that power.
    private func captureCurrentFrame() {
        capturingFrame = true
        Task {
            let snapshot = await tool.extractMediaSnapshot()
            capturedFrame = snapshot.videoFrame
            frameStatusText = snapshot.videoFrameStatus
            captionSummary = Self.captionSummaryText(
                subtitles: snapshot.captions, danmaku: snapshot.danmaku)
            audioSummary = Self.audioSummaryText(
                state: snapshot.audioState, level: snapshot.audioLevel, note: snapshot.audioNote)
            if snapshot.videoFrame != nil {
                bubbleText = "画面我截到了。\(audioSummary)。\(captionSummary)"
            } else {
                bubbleText = "\(snapshot.videoFrameStatus)。不过这页我还能读：\(captionSummary)；\(audioSummary)。"
            }
            capturingFrame = false
        }
    }

    /// True transcription: capture ~30 s of audio in-page and
    /// transcribe on-device (whisper, or system fallback). The
    /// result lands in the media panel and in BrowserSnapshot
    /// for the engine; failures show their honest layer.
    private func runTranscribe() async {
        transcriptStatus = "抓音频中……"
        let result = await tool.transcribeCurrentVideo()
        transcriptText = result.text
        transcriptStatus = result.status
        if let text = result.text {
            bubbleText = "听到了（\(result.windowText)）：\(text.prefix(80))……"
        } else {
            bubbleText = result.status
        }
    }

    private func refreshMediaSummary() async {
        let status = await tool.mediaStatus()
        if status.hasVideo {
            await refreshCaptionsAndAudio()
        } else {
            captionSummary = "暂未抓到字幕/弹幕"
            audioSummary = "这页没有视频"
        }
    }

    private func refreshCaptionsAndAudio() async {
        guard !capturingFrame else { return }
        let details = await tool.extractCaptionDetails()
        let audio = await tool.audioStatus()
        captionSummary = Self.captionSummaryText(
            subtitles: details.subtitles, danmaku: details.danmaku)
        audioSummary = Self.audioSummaryText(
            state: audio.state, level: audio.level, note: audio.note)
    }

    private static func captionSummaryText(subtitles: [String], danmaku: [String]) -> String {
        var parts: [String] = []
        if !subtitles.isEmpty {
            parts.append("字幕：" + subtitles.prefix(2).joined(separator: " / "))
        }
        if !danmaku.isEmpty {
            parts.append("弹幕：" + danmaku.prefix(3).joined(separator: " / "))
        }
        return parts.isEmpty ? "暂未抓到字幕/弹幕" : parts.joined(separator: "\n")
    }

    private static func audioSummaryText(state: BrowserAudioState, level: Double?, note: String) -> String {
        switch state {
        case .audible:
            if let level {
                return String(format: "有声（电平 %.3f）", level)
            }
            return "有声"
        case .silent:
            return note.isEmpty ? "无声" : "无声（\(note)）"
        case .unknown:
            return note.isEmpty ? "测不到声音状态" : note
        case .noVideo:
            return "这页没有视频"
        }
    }

    private var clickConfirmationPresented: Binding<Bool> {
        Binding(
            get: { tool.pendingClickText != nil },
            set: { presented in
                if !presented { tool.resolvePendingClick(approved: false) }
            })
    }
}
