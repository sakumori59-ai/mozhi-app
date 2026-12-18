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
/// text, video frames, subtitles/danmaku, transcripts, and safe
/// audio-level state.
///
/// Auto-watch (她自己实时看, default on): while a video plays
/// she polls playback state, captures a frame every 5 s,
/// follows captions/transcripts, and reacts on her own —
/// streamed into the bubble — when the picture visibly changes
/// or new spoken text arrives, at most once per cooldown.
/// iuL no longer has to tap「看看画面」for her to look; the
/// button and the bubble text field remain as immediate,
/// cooldown-exempt ways to get her attention.
struct BrowserView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var chatStore: ChatStore
    /// Opened from a tapped search/citation link; nil = home.
    var initialURL: String? = nil
    /// Tab-hosted close (0.4.2): switches back to the
    /// chat tab. Nil keeps the sheet dismiss.
    var onClose: (() -> Void)? = nil

    @StateObject private var tool = BrowserTool()
    @StateObject private var visionService = VisionService.shared
    @State private var lookingAtFrame = false
    @State private var addressText = ""
    @FocusState private var addressFieldFocused: Bool

    @State private var bubbleVisible = true
    @State private var bubbleExpanded = true
    @State private var bubbleText = "陪你刷呢。视频一播我就自己看，画面变了会说话；你也可以点「看看画面」叫我立刻看。"
    @State private var readingPage = false
    @State private var bubbleInput = ""
    @FocusState private var bubbleInputFocused: Bool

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

    // MARK: Auto-watch state

    /// She watches on her own; iuL can turn it off in the bubble.
    @AppStorage("autoWatchEnabled") private var autoWatchEnabled = true
    /// Bubble reactions read aloud (still gated by the master
    /// read-aloud switch in SpeechOutputService).
    @AppStorage("autoWatchSpeak") private var autoWatchSpeak = true
    @State private var watchPhase: WatchPhase = .waitingForVideo
    @State private var lastFrameAt: Date?
    @State private var lastReactionAt: Date?
    @State private var frameCaptureFailures = 0
    @State private var frameDegraded = false
    /// Fingerprint / text keys as of her last reaction; change
    /// is judged against these baselines, not the last tick.
    @State private var reactedFingerprint: [UInt8]?
    @State private var latestFingerprint: [UInt8]?
    @State private var reactedCaptionKey = ""
    @State private var latestCaptionKey = ""
    @State private var reactedDanmakuKey = ""
    @State private var latestDanmakuKey = ""
    @State private var reactedTranscriptKey = ""
    @State private var latestCaptions: [String] = []
    @State private var latestDanmaku: [String] = []
    @State private var wasPlaying = false
    @State private var autoCapturing = false
    @State private var lastWatchPageKey = ""

    private enum WatchPhase {
        case waitingForVideo
        case watching
        case paused
        case degraded
    }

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
            if let initialURL, !initialURL.isEmpty {
                tool.loadAddress(initialURL)
            } else if tool.urlString.isEmpty {
                tool.loadAddress("https://www.bing.com")
            }
        }
        .onChange(of: tool.urlString) { _, newValue in
            if !addressFieldFocused {
                addressText = newValue
            }
            // New page: her change baselines belong to the old
            // video; reset so the next playing video gets a
            // fresh first reaction instead of a stale diff.
            // Host+path only, so SPA hash/query churn on the
            // same video does not reset her rhythm.
            let pageKey = Self.pageKey(for: newValue)
            if pageKey != lastWatchPageKey {
                lastWatchPageKey = pageKey
                resetWatchBaselines()
            }
        }
        .onChange(of: tool.lastTranscript) { _, newValue in
            // Transcript arrival is a change signal; the watch
            // loop picks it up on its next tick (cooldown still
            // applies to proactive reactions).
            if let newValue, !newValue.isEmpty {
                transcriptText = newValue
            }
        }
        .task(id: autoWatchTaskID) {
            guard autoWatchEnabled && bubbleVisible && scenePhase == .active else { return }
            await autoWatchLoop()
        }
        .task(id: autoCaptionUpdates && bubbleVisible && !autoWatchEnabled) {
            // Manual mode only: with auto-watch on, its loop
            // drives the same 15 s caption refresh.
            guard autoCaptionUpdates && bubbleVisible && !autoWatchEnabled else { return }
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

            Button { if let onClose { onClose() } else { dismiss() } } label: {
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
                Text(displayBubbleText)
                    .font(.footnote)
                    .foregroundStyle(theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Text(watchStatusText)
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryText)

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

                    Button {
                        lookAtFrame()
                    } label: {
                        HStack(spacing: 4) {
                            if lookingAtFrame {
                                ProgressView().controlSize(.mini)
                            }
                            Text("让她看看")
                                .font(.footnote.bold())
                        }
                    }
                    .disabled(readingPage || capturingFrame || lookingAtFrame)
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
                    Text("她自己看")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    Toggle("", isOn: $autoWatchEnabled)
                        .labelsHidden()
                        .controlSize(.small)
                }

                HStack(spacing: 8) {
                    Text("反应念出声")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    Toggle("", isOn: $autoWatchSpeak)
                        .labelsHidden()
                        .controlSize(.small)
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

                HStack(spacing: 6) {
                    TextField("跟她说一句", text: $bubbleInput)
                        .focused($bubbleInputFocused)
                        .font(.footnote)
                        .submitLabel(.send)
                        .onSubmit { sendBubbleNote() }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(theme.background.opacity(0.65), in: Capsule())
                        .overlay(Capsule().stroke(theme.border, lineWidth: 1))
                    Button {
                        sendBubbleNote()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(theme.accent)
                    }
                    .accessibilityLabel("说给她听")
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

    /// Her streamed reaction wins the bubble; the static text
    /// is only the before-first-reaction placeholder and the
    /// manual summary fallback.
    private var displayBubbleText: String {
        chatStore.reactionText.isEmpty ? bubbleText : chatStore.reactionText
    }

    private var watchStatusText: String {
        guard autoWatchEnabled else { return "自动观看关着，点「看看画面」我才看" }
        switch watchPhase {
        case .waitingForVideo:
            return "她在等视频出现"
        case .watching:
            if let lastFrameAt {
                return "她在看 · 刚抓帧 \(Self.timeText(lastFrameAt))"
            }
            return "她在看"
        case .paused:
            return "视频停着，她等着"
        case .degraded:
            return "这站截不到帧，她靠字幕和转写跟"
        }
    }

    private var autoWatchTaskID: String {
        "\(autoWatchEnabled)-\(bubbleVisible)-\(scenePhase == .active)"
    }

    private static func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    private static func pageKey(for urlString: String) -> String {
        guard let components = URLComponents(string: urlString) else { return urlString }
        return (components.host ?? "") + components.path
    }

    private func resetWatchBaselines() {
        reactedFingerprint = nil
        latestFingerprint = nil
        reactedCaptionKey = ""
        latestCaptionKey = ""
        reactedDanmakuKey = ""
        latestDanmakuKey = ""
        reactedTranscriptKey = ""
        latestCaptions = []
        latestDanmaku = []
        lastReactionAt = nil
        lastFrameAt = nil
        frameCaptureFailures = 0
        frameDegraded = false
        wasPlaying = false
        watchPhase = .waitingForVideo
    }

    /// The auto-watch loop. Polls playback every 2 s; while a
    /// video plays she captures a frame every 5 s and refreshes
    /// captions/audio every 15 s (transcription keeps its own
    /// 30 s loop). A reaction fires when the picture changed
    /// versus her last reaction, new captions/danmaku arrived,
    /// or a new transcript landed — at most once per cooldown,
    /// and never while the picture is static and silent. The
    /// first playing tick reacts immediately so opening a
    /// video gets her voice within seconds, no taps needed.
    private func autoWatchLoop() async {
        var nextFrameAt = Date.distantPast
        var nextCaptionAt = Date.distantPast
        while !Task.isCancelled {
            let status = await tool.mediaStatus()
            if Task.isCancelled { break }
            let now = Date()

            if !status.hasVideo {
                watchPhase = .waitingForVideo
                wasPlaying = false
            } else if !status.isPlaying {
                watchPhase = .paused
                wasPlaying = false
            } else {
                let justStarted = !wasPlaying
                wasPlaying = true
                watchPhase = frameDegraded ? .degraded : .watching

                if justStarted {
                    nextFrameAt = now
                    nextCaptionAt = now
                }
                if now >= nextFrameAt {
                    await autoCaptureFrame()
                    nextFrameAt = now.addingTimeInterval(
                        frameDegraded
                            ? AutoWatchConfig.degradedFrameRetrySeconds
                            : AutoWatchConfig.frameIntervalSeconds)
                }
                if now >= nextCaptionAt {
                    await autoRefreshCaptions()
                    nextCaptionAt = now.addingTimeInterval(
                        AutoWatchConfig.captionIntervalSeconds)
                }
                await maybeReact(force: justStarted)
            }

            try? await Task.sleep(for: .seconds(AutoWatchConfig.pollIntervalSeconds))
        }
    }

    private func autoCaptureFrame() async {
        // Separate flag from the manual button's spinner so the
        // 5 s cadence does not flicker the button states.
        guard !autoCapturing && !capturingFrame else { return }
        autoCapturing = true
        defer { autoCapturing = false }
        let result = await tool.captureVideoFrameResult()
        switch result {
        case .captured(let image):
            capturedFrame = image
            frameStatusText = result.statusText
            lastFrameAt = Date()
            frameCaptureFailures = 0
            frameDegraded = false
            latestFingerprint = BrowserTool.frameFingerprint(image)
        case .unavailable(let reason):
            frameStatusText = reason
            frameCaptureFailures += 1
            if frameCaptureFailures >= AutoWatchConfig.frameFailureLimit {
                frameDegraded = true
                watchPhase = .degraded
            }
        }
    }

    private func autoRefreshCaptions() async {
        let details = await tool.extractCaptionDetails()
        let audio = await tool.audioStatus()
        latestCaptions = details.subtitles
        latestDanmaku = details.danmaku
        latestCaptionKey = details.subtitles.joined(separator: "|")
        latestDanmakuKey = details.danmaku.joined(separator: "|")
        captionSummary = Self.captionSummaryText(
            subtitles: details.subtitles, danmaku: details.danmaku)
        audioSummary = Self.audioSummaryText(
            state: audio.state, level: audio.level, note: audio.note)
    }

    /// Change gate + cooldown. `force` is the first playing
    /// tick and iuL's manual taps: react now, cooldown exempt.
    private func maybeReact(force: Bool = false, userNote: String = "") async {
        // Proactive reactions never pile onto a running one;
        // iuL's manual taps preempt (react() cancels the old).
        guard force || !chatStore.isReacting else { return }
        let frameChanged: Bool
        if let latestFingerprint, let reactedFingerprint {
            frameChanged = BrowserTool.frameDifference(latestFingerprint, reactedFingerprint)
                >= AutoWatchConfig.frameChangeThreshold
        } else {
            frameChanged = latestFingerprint != nil && reactedFingerprint == nil
        }
        let captionsChanged = !latestCaptionKey.isEmpty && latestCaptionKey != reactedCaptionKey
        let danmakuChanged = !latestDanmakuKey.isEmpty && latestDanmakuKey != reactedDanmakuKey
        let transcriptKey = tool.lastTranscript ?? ""
        let transcriptChanged = !transcriptKey.isEmpty && transcriptKey != reactedTranscriptKey

        guard force || frameChanged || captionsChanged || danmakuChanged || transcriptChanged else { return }
        if !force, let lastReactionAt {
            // Danmaku-only churn gets the long cooldown; a real
            // picture/subtitle/transcript change uses the short
            // one. Baselines only move on reaction, so a change
            // blocked by cooldown still counts when it expires.
            let danmakuOnly = danmakuChanged && !frameChanged && !captionsChanged && !transcriptChanged
            let cooldown = danmakuOnly
                ? AutoWatchConfig.danmakuOnlyCooldownSeconds
                : AutoWatchConfig.reactionCooldownSeconds
            if Date().timeIntervalSince(lastReactionAt) < cooldown {
                return
            }
        }

        var notes: [String] = []
        if frameChanged { notes.append("画面刚变了") }
        if captionsChanged { notes.append("刚有新字幕") }
        if danmakuChanged && !captionsChanged { notes.append("弹幕在刷") }
        if transcriptChanged { notes.append("刚听清一段声音") }
        if frameDegraded { notes.append("这站截不到帧，只能靠字幕和声音") }

        let pageText = await tool.extractText()
        reactedFingerprint = latestFingerprint
        reactedCaptionKey = latestCaptionKey
        reactedDanmakuKey = latestDanmakuKey
        reactedTranscriptKey = transcriptKey
        lastReactionAt = Date()
        chatStore.react(
            pageTitle: tool.pageTitle,
            pageText: pageText,
            captions: (latestCaptions + latestDanmaku).joined(separator: " / "),
            transcript: transcriptKey,
            userNote: userNote,
            frameNote: notes.joined(separator: "，"),
            speakAloud: autoWatchSpeak)
    }

    /// iuL speaks to her from the bubble: immediate reaction,
    /// cooldown exempt, his words ride along as userNote.
    private func sendBubbleNote() {
        let note = bubbleInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return }
        bubbleInput = ""
        bubbleInputFocused = false
        Task {
            if autoWatchEnabled {
                await autoCaptureFrame()
                await autoRefreshCaptions()
            }
            await maybeReact(force: true, userNote: note)
        }
    }

    /// Manual page read: shows what she can see and, with
    /// auto-watch on, turns it into an immediate reaction.
    private func readCurrentPage() {
        readingPage = true
        Task {
            let snapshot = await tool.extractSnapshot()
            let preview = snapshot.text
                .replacingOccurrences(of: "\n", with: " ")
                .prefix(120)
            latestCaptions = snapshot.captions
            latestDanmaku = snapshot.danmaku
            latestCaptionKey = snapshot.captions.joined(separator: "|")
            latestDanmakuKey = snapshot.danmaku.joined(separator: "|")
            captionSummary = Self.captionSummaryText(
                subtitles: snapshot.captions, danmaku: snapshot.danmaku)
            audioSummary = Self.audioSummaryText(
                state: snapshot.audioState, level: snapshot.audioLevel, note: snapshot.audioNote)
            bubbleText = "这页叫「\(snapshot.title)」。我能看到 \(snapshot.links.count) 个链接、\(snapshot.imageAlts.count) 张带说明的图。开头是：\(preview)……"
            readingPage = false
            if autoWatchEnabled {
                await maybeReact(force: true)
            }
        }
    }

    /// Manual「看看画面」: capture now and react immediately,
    /// cooldown exempt. Auto-watch uses the same capture path
    /// on its own cadence.
    private func captureCurrentFrame() {
        capturingFrame = true
        Task {
            let snapshot = await tool.extractMediaSnapshot()
            capturedFrame = snapshot.videoFrame
            frameStatusText = snapshot.videoFrameStatus
            if let frame = snapshot.videoFrame {
                lastFrameAt = Date()
                latestFingerprint = BrowserTool.frameFingerprint(frame)
                frameCaptureFailures = 0
                frameDegraded = false
            }
            latestCaptions = snapshot.captions
            latestDanmaku = snapshot.danmaku
            latestCaptionKey = snapshot.captions.joined(separator: "|")
            latestDanmakuKey = snapshot.danmaku.joined(separator: "|")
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
            await maybeReact(force: true)
        }
    }

    /// "让她看看": capture the current frame and feed it to the
    /// vision service. Until the vision model is imported she
    /// says so honestly and leans on captions/transcript.
    private func lookAtFrame() {
        lookingAtFrame = true
        Task {
            let snapshot = await tool.extractMediaSnapshot()
            capturedFrame = snapshot.videoFrame
            frameStatusText = snapshot.videoFrameStatus
            captionSummary = Self.captionSummaryText(
                subtitles: snapshot.captions, danmaku: snapshot.danmaku)
            audioSummary = Self.audioSummaryText(
                state: snapshot.audioState, level: snapshot.audioLevel, note: snapshot.audioNote)
            if let frame = snapshot.videoFrame {
                let description = await visionService.describe(
                    image: frame, prompt: "陪他看视频，说说画面里有什么")
                bubbleText = description
            } else {
                bubbleText = "\(snapshot.videoFrameStatus)。这帧我看不了，不过字幕和声音我还能跟：\(captionSummary)"
            }
            lookingAtFrame = false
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
            // Fresh transcript is a change signal; auto-watch
            // reacts to it right away instead of waiting for
            // the next cooldown window.
            if autoWatchEnabled {
                await maybeReact(force: true)
            }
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
