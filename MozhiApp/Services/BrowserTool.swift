import Foundation
import UIKit
import WebKit
import Combine

/// Auto-watch ("她自己实时看") tuning, all in one place so
/// real-device calibration touches exactly one struct. The
/// bubble no longer waits for iuL to tap「看看画面」: while a
/// video plays she captures frames herself, follows captions
/// and transcripts, and reacts on her own when something
/// actually changes.
struct AutoWatchConfig {
    /// How often playback state is polled.
    static let pollIntervalSeconds: TimeInterval = 2
    /// Frame capture cadence while playing.
    static let frameIntervalSeconds: TimeInterval = 5
    /// Subtitle/danmaku refresh cadence.
    static let captionIntervalSeconds: TimeInterval = 15
    /// Minimum gap between her proactive reactions (same
    /// rhythm as the Xiaoshou co-browsing rule: speak during
    /// long videos, but not constantly).
    static let reactionCooldownSeconds: TimeInterval = 15
    /// Danmaku churns constantly on busy videos; a danmaku-only
    /// change (static picture, no new subtitles/transcript)
    /// needs this longer gap so she does not narrate the
    /// comment stream.
    static let danmakuOnlyCooldownSeconds: TimeInterval = 45
    /// Mean absolute grayscale difference (0...1) on a 32x32
    /// fingerprint above which the picture counts as changed.
    static let frameChangeThreshold: Double = 0.06
    /// Consecutive capture failures before auto-watch degrades
    /// to caption/transcript-driven reactions.
    static let frameFailureLimit = 2
    /// While degraded, retry frame capture this often (the
    /// player may switch to a capturable stream).
    static let degradedFrameRetrySeconds: TimeInterval = 30
}

/// One link extracted from the current page.
struct BrowserLink: Identifiable, Equatable {
    let text: String
    let href: String
    var id: String { href + "|" + text }
}

/// What can be known about the current video's sound without
/// taking over iuL's audio path. `.unknown` is an honest result:
/// cross-origin media is not routed through WebAudio because a
/// non-CORS media element source can silence playback.
enum BrowserAudioState: String {
    case audible
    case silent
    case unknown
    case noVideo

    var displayText: String {
        switch self {
        case .audible: return "有声"
        case .silent: return "无声"
        case .unknown: return "测不到声音状态"
        case .noVideo: return "这页没有视频"
        }
    }
}

/// Detailed audio probe result. `level` is a normalized RMS value
/// in 0...1 when measurement is safe and available.
struct BrowserAudioStatus {
    let level: Double?
    let state: BrowserAudioState
    let note: String
}

/// Captions split by source so the bubble and engine do not mix
/// spoken subtitles with Bilibili-style danmaku.
struct BrowserCaptionDetails {
    let subtitles: [String]
    let danmaku: [String]

    var all: [String] { subtitles + danmaku }
}

/// Playback state for the page's primary video, used by the
/// 15-second caption refresh loop.
struct BrowserMediaStatus {
    let hasVideo: Bool
    let isPlaying: Bool
    let currentTime: Double
    let duration: Double?
    let isMuted: Bool
    let volume: Double
}

/// Rich frame-capture result. The simple `captureVideoFrame()`
/// interface returns only the image; this result preserves the
/// honest reason when a site cannot provide a frame.
enum VideoFrameCaptureResult {
    case captured(UIImage)
    case unavailable(String)

    var image: UIImage? {
        if case .captured(let image) = self { return image }
        return nil
    }

    var statusText: String {
        switch self {
        case .captured: return "已截到当前画面"
        case .unavailable(let reason): return reason
        }
    }
}

/// Result of one「听听在说什么」attempt: captured web audio
/// transcribed on-device. `text == nil` always carries the honest
/// layer that stopped (no video / DRM / CORS / decode / engine).
struct BrowserTranscriptResult {
    let text: String?
    let status: String
    /// Which slice of the video was transcribed, e.g.
    /// "最近约 30 秒（00:12–00:42）".
    let windowText: String
    let engine: String?
}

/// Raw captured audio window handed to TranscribeService.
struct BrowserAudioCapture {
    let data: Data
    /// hls-ts / hls-fmp4 / mp4 / m4s / m4a / aac / mp3
    let format: String
    let windowText: String
    let truncated: Bool
}

/// A readable snapshot of the current page, fed to the local 莫栀
/// so she can react to what iuL is looking at (co-browsing).
/// Video frames are included only by `extractMediaSnapshot()`;
/// ordinary snapshots leave `videoFrame` nil to save power.
struct BrowserSnapshot {
    let title: String
    let url: String
    /// Visible body text, truncated (see BrowserTool.textLimit).
    let text: String
    let links: [BrowserLink]
    /// alt texts of images on the page (deduped, capped).
    let imageAlts: [String]
    /// Current subtitle cues from the primary video's text tracks.
    let captions: [String]
    /// Visible danmaku, capped at 20 by the extraction script.
    let danmaku: [String]
    /// Normalized RMS level when safely measurable.
    let audioLevel: Double?
    let audioState: BrowserAudioState
    let audioNote: String
    /// JPEG-decoded current video frame, at most 640 px wide.
    let videoFrame: UIImage?
    /// Human-readable frame result, including tainted-canvas and
    /// no-video reasons.
    let videoFrameStatus: String
    /// Latest on-device transcript of the video's audio, when
    /// iuL asked her to listen. Nil until then or on failure.
    let transcript: String?
    /// Transcript status/window note, honest on failure.
    let transcriptStatus: String

    /// Compact text form for the chat engine. The frame itself is
    /// intentionally not base64-encoded into a text prompt; it is
    /// available to the UI and to a future vision-capable engine.
    func engineContext(maxTextLength: Int = 2000) -> String {
        let clippedText = String(text.prefix(maxTextLength))
        let captionText = captions.isEmpty ? "无" : captions.joined(separator: " / ")
        let danmakuText = danmaku.isEmpty ? "无" : danmaku.joined(separator: " / ")
        let levelText = audioLevel.map { String(format: "%.3f", $0) } ?? "测不到"
        let transcriptText = transcript ?? "无（\(transcriptStatus)）"
        return """
        [浏览器页面]
        标题：\(title)
        地址：\(url)
        正文：\(clippedText)
        当前字幕：\(captionText)
        可见弹幕：\(danmakuText)
        声音：\(audioState.displayText)（电平 \(levelText)；\(audioNote)）
        视频画面：\(videoFrameStatus)
        声音转写：\(transcriptText)
        """
    }
}

/// The tool surface the chat engine will call to browse with iuL.
/// Read operations (extract/scroll) run directly; anything that
/// changes page state by clicking is a strong action and must go
/// through iuL's confirmation first, same rule as PC takeover.
protocol BrowserTooling: AnyObject {
    func load(url: URL)
    func extractText() async -> String
    func extractLinks() async -> [BrowserLink]
    func extractSnapshot() async -> BrowserSnapshot
    /// Snapshot plus one on-demand video-frame capture attempt.
    func extractMediaSnapshot() async -> BrowserSnapshot
    /// Captures the primary playing video's current frame.
    /// Returns nil for no video, an unready video, protected or
    /// cross-origin-tainted canvas output, or a decode failure.
    func captureVideoFrame() async -> UIImage?
    /// Same capture with the honest unavailable reason preserved.
    func captureVideoFrameResult() async -> VideoFrameCaptureResult
    /// Current subtitles followed by visible danmaku.
    func extractCaptions() async -> [String]
    func extractCaptionDetails() async -> BrowserCaptionDetails
    /// Normalized RMS level when WebAudio measurement is safe;
    /// nil means the level is unknown, not necessarily silent.
    func audioLevel() async -> Double?
    func audioStatus() async -> BrowserAudioStatus
    func mediaStatus() async -> BrowserMediaStatus
    /// Captures roughly the last 30 seconds of the primary
    /// video's audio (HLS segments / progressive range / DASH
    /// segments, 8 MB cap) and transcribes it on-device.
    /// Every failure layer reports its own honest reason.
    func transcribeCurrentVideo() async -> BrowserTranscriptResult
    func scroll(by dy: CGFloat) async
    /// Clicks the first visible element whose text contains
    /// `text`. Returns false when iuL declines the confirmation
    /// or no matching element exists.
    func clickText(_ text: String) async -> Bool
}

/// WKWebView-backed browser tool ("小电脑"). Owns the web view so
/// BrowserView stays a thin SwiftUI shell and the engine can hold
/// the same instance later. All page reading goes through JS
/// injection; nothing here talks to the network directly — the
/// web view loads over iuL's own connection.
@MainActor
final class BrowserTool: NSObject, ObservableObject, BrowserTooling {
    /// Visible-text cap for snapshots: enough for her to react,
    /// small enough to fit a 4B model's context alongside chat.
    static let textLimit = 4000
    static let linkLimit = 50
    static let imageAltLimit = 30
    static let captionLimit = 20
    static let danmakuLimit = 20
    static let videoFrameMaxWidth = 640
    /// RMS above this is treated as audible rather than room
    /// silence or a momentary gap between syllables.
    static let audibleRMSThreshold = 0.008
    /// Transcription window: roughly the last 30 seconds of
    /// audio, at most 8 MB of captured bytes per attempt.
    static let transcribeWindowSeconds = 30
    static let transcribeMaxBytes = 8 * 1024 * 1024

    let webView: WKWebView

    @Published private(set) var pageTitle: String = ""
    @Published private(set) var urlString: String = ""
    @Published private(set) var estimatedProgress: Double = 0
    @Published private(set) var isLoading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    /// Set while clickText waits for iuL's confirmation; the view
    /// presents a confirmation dialog bound to this value.
    @Published private(set) var pendingClickText: String?
    /// Latest transcript + its honest status, folded into every
    /// snapshot so the engine hears what iuL asked her to hear.
    @Published private(set) var lastTranscript: String?
    @Published private(set) var lastTranscriptStatus: String = "还没听过这页的声音"
    @Published private(set) var isTranscribing = false

    private var cancellables = Set<AnyCancellable>()
    private var clickContinuation: CheckedContinuation<Bool, Never>?

    override init() {
        let config = WKWebViewConfiguration()
        // Video sites (Bilibili etc.) must play inline and without
        // a tap-to-play gate when iuL opens a video page.
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.websiteDataStore = .default()

        webView = WKWebView(frame: .zero, configuration: config)
        // Present as mobile Safari so sites serve their mobile web
        // UI (the default WKWebView UA is often treated as desktop
        // or bot by video sites).
        webView.customUserAgent =
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) " +
            "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 " +
            "Mobile/15E148 Safari/604.1"
        webView.allowsBackForwardNavigationGestures = true

        super.init()
        webView.navigationDelegate = self
        bindPublishers()
    }

    // MARK: - Navigation

    func load(url: URL) {
        webView.load(URLRequest(url: url))
    }

    /// Address-bar entry: a full URL loads as-is, a bare domain
    /// gets https://, anything else becomes a web search.
    func loadAddress(_ raw: String) {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        if let url = URL(string: input),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            load(url: url)
            return
        }
        if !input.contains(" "), input.contains("."),
           let url = URL(string: "https://" + input) {
            load(url: url)
            return
        }
        let query = input.addingPercentEncoding(
            withAllowedCharacters: .urlQueryAllowed) ?? input
        if let url = URL(string: "https://www.bing.com/search?q=\(query)") {
            load(url: url)
        }
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }
    func reload() { webView.reload() }
    func stopLoading() { webView.stopLoading() }

    // MARK: - Page reading (JS injection)

    func extractText() async -> String {
        let js = """
        (function() {
          var t = document.body ? (document.body.innerText || '') : '';
          return t.replace(/\\n{3,}/g, '\\n\\n').slice(0, \(Self.textLimit));
        })()
        """
        return await evaluateString(js) ?? ""
    }

    func extractLinks() async -> [BrowserLink] {
        let js = """
        (function() {
          var seen = {}, out = [];
          var nodes = document.querySelectorAll('a[href]');
          for (var i = 0; i < nodes.length && out.length < \(Self.linkLimit); i++) {
            var a = nodes[i];
            var href = a.href || '';
            var text = (a.innerText || a.textContent || '').trim().replace(/\\s+/g, ' ');
            if (!href || href.indexOf('javascript:') === 0) continue;
            var key = href + '|' + text;
            if (seen[key]) continue;
            seen[key] = true;
            out.push({text: text.slice(0, 80), href: href});
          }
          return JSON.stringify(out);
        })()
        """
        guard let json = await evaluateString(js),
              let data = json.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: String]]
        else { return [] }
        return raw.compactMap { item in
            guard let href = item["href"] else { return nil }
            return BrowserLink(text: item["text"] ?? "", href: href)
        }
    }

    func extractSnapshot() async -> BrowserSnapshot {
        await makeSnapshot(frameResult: nil)
    }

    /// Media snapshot used by「看看画面」: page text, captions,
    /// audio state, and exactly one on-demand frame capture.
    func extractMediaSnapshot() async -> BrowserSnapshot {
        let frameResult = await captureVideoFrameResult()
        return await makeSnapshot(frameResult: frameResult)
    }

    private func makeSnapshot(frameResult: VideoFrameCaptureResult?) async -> BrowserSnapshot {
        let js = """
        (function() {
          var text = document.body ? (document.body.innerText || '') : '';
          text = text.replace(/\\n{3,}/g, '\\n\\n').slice(0, \(Self.textLimit));
          var seenL = {}, links = [];
          var nodes = document.querySelectorAll('a[href]');
          for (var i = 0; i < nodes.length && links.length < \(Self.linkLimit); i++) {
            var a = nodes[i];
            var href = a.href || '';
            var lt = (a.innerText || a.textContent || '').trim().replace(/\\s+/g, ' ');
            if (!href || href.indexOf('javascript:') === 0) continue;
            var key = href + '|' + lt;
            if (seenL[key]) continue;
            seenL[key] = true;
            links.push({text: lt.slice(0, 80), href: href});
          }
          var seenI = {}, alts = [];
          var imgs = document.querySelectorAll('img[alt]');
          for (var j = 0; j < imgs.length && alts.length < \(Self.imageAltLimit); j++) {
            var alt = (imgs[j].getAttribute('alt') || '').trim();
            if (!alt || seenI[alt]) continue;
            seenI[alt] = true;
            alts.push(alt.slice(0, 80));
          }
          return JSON.stringify({
            title: document.title || '',
            url: location.href,
            text: text,
            links: links,
            imageAlts: alts
          });
        })()
        """

        let captions = await extractCaptionDetails()
        let audio = await audioStatus()
        let fallback = BrowserSnapshot(
            title: pageTitle,
            url: urlString,
            text: "",
            links: [],
            imageAlts: [],
            captions: captions.subtitles,
            danmaku: captions.danmaku,
            audioLevel: audio.level,
            audioState: audio.state,
            audioNote: audio.note,
            videoFrame: frameResult?.image,
            videoFrameStatus: frameResult?.statusText ?? "未抓帧（点「看看画面」时才抓）",
            transcript: lastTranscript,
            transcriptStatus: lastTranscriptStatus)
        guard let obj = await evaluateJSON(js) else { return fallback }
        let links = (obj["links"] as? [[String: String]] ?? []).compactMap { item in
            item["href"].map { BrowserLink(text: item["text"] ?? "", href: $0) }
        }
        return BrowserSnapshot(
            title: obj["title"] as? String ?? pageTitle,
            url: obj["url"] as? String ?? urlString,
            text: obj["text"] as? String ?? "",
            links: links,
            imageAlts: obj["imageAlts"] as? [String] ?? [],
            captions: captions.subtitles,
            danmaku: captions.danmaku,
            audioLevel: audio.level,
            audioState: audio.state,
            audioNote: audio.note,
            videoFrame: frameResult?.image,
            videoFrameStatus: frameResult?.statusText ?? "未抓帧（点「看看画面」时才抓）",
            transcript: lastTranscript,
            transcriptStatus: lastTranscriptStatus)
    }

    // MARK: - Video frame, captions, and audio state

    /// JS helper shared by media probes. It prefers a ready,
    /// actually-playing video (`currentTime > 0`, not paused or
    /// ended), then the largest visible ready video.
    private var primaryVideoJS: String {
        """
        function mozhiVisibleArea(el) {
          var r = el.getBoundingClientRect();
          var w = Math.max(0, Math.min(r.right, window.innerWidth) - Math.max(r.left, 0));
          var h = Math.max(0, Math.min(r.bottom, window.innerHeight) - Math.max(r.top, 0));
          return w * h;
        }
        function mozhiPrimaryVideo() {
          var videos = Array.prototype.slice.call(document.querySelectorAll('video'));
          var ready = videos.filter(function(v) {
            return v.readyState >= 2 && v.videoWidth > 0 && v.videoHeight > 0;
          });
          if (!ready.length) return null;
          ready.sort(function(a, b) {
            var aPlaying = (!a.paused && !a.ended && a.currentTime > 0) ? 1 : 0;
            var bPlaying = (!b.paused && !b.ended && b.currentTime > 0) ? 1 : 0;
            if (aPlaying !== bPlaying) return bPlaying - aPlaying;
            return mozhiVisibleArea(b) - mozhiVisibleArea(a);
          });
          return ready[0];
        }
        """
    }

    func captureVideoFrame() async -> UIImage? {
        await captureVideoFrameResult().image
    }

    /// 32x32 grayscale fingerprint of a captured frame, used by
    /// auto-watch to tell "the picture changed" from "same
    /// scene, new compression noise" without a vision model.
    /// Returns 1024 bytes (0...255) or nil when the image has
    /// no drawable backing.
    static func frameFingerprint(_ image: UIImage) -> [UInt8]? {
        guard let cgImage = image.cgImage else { return nil }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side)
        guard let context = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
        return pixels
    }

    /// Mean absolute difference between two fingerprints,
    /// normalized to 0...1. Mismatched sizes count as fully
    /// changed (a resolution switch is a scene change).
    static func frameDifference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        var total = 0
        for i in a.indices {
            total += abs(Int(a[i]) - Int(b[i]))
        }
        return Double(total) / Double(a.count) / 255.0
    }

    func captureVideoFrameResult() async -> VideoFrameCaptureResult {
        let js = """
        (function() {
          \(primaryVideoJS)
          function fail(status, message) {
            return JSON.stringify({status: status, message: message});
          }
          var video = mozhiPrimaryVideo();
          if (!video) return fail('no-video', '这页没有能截帧的视频');
          try {
            var scale = Math.min(1, \(Self.videoFrameMaxWidth) / video.videoWidth);
            var width = Math.max(1, Math.round(video.videoWidth * scale));
            var height = Math.max(1, Math.round(video.videoHeight * scale));
            var canvas = document.createElement('canvas');
            canvas.width = width;
            canvas.height = height;
            var ctx = canvas.getContext('2d');
            if (!ctx) return fail('error', '这站截不到帧：浏览器拿不到画布');
            ctx.drawImage(video, 0, 0, width, height);
            var dataURL;
            try {
              dataURL = canvas.toDataURL('image/jpeg', 0.7);
            } catch (e) {
              if (e && (e.name === 'SecurityError' || /taint|security|cross-origin/i.test(String(e.message || e)))) {
                return fail('tainted', '这站截不到帧：视频画面跨域受限');
              }
              return fail('error', '这站截不到帧：' + String((e && e.message) || e || '未知错误'));
            }
            if (!dataURL || dataURL.indexOf('data:image/jpeg;base64,') !== 0) {
              return fail('error', '这站截不到帧：画面导出失败');
            }
            return JSON.stringify({
              status: 'ok',
              dataURL: dataURL,
              width: width,
              height: height,
              currentTime: video.currentTime || 0
            });
          } catch (e) {
            if (e && (e.name === 'SecurityError' || /taint|security|cross-origin/i.test(String(e.message || e)))) {
              return fail('tainted', '这站截不到帧：视频画面跨域受限');
            }
            return fail('error', '这站截不到帧：' + String((e && e.message) || e || '未知错误'));
          }
        })()
        """
        guard let obj = await evaluateJSON(js) else {
            return .unavailable("这站截不到帧：页面没有返回画面")
        }
        guard obj["status"] as? String == "ok",
              let dataURL = obj["dataURL"] as? String,
              let comma = dataURL.firstIndex(of: ",")
        else {
            let message = obj["message"] as? String ?? "这站截不到帧"
            return .unavailable(message)
        }
        let base64 = String(dataURL[dataURL.index(after: comma)...])
        guard let data = Data(base64Encoded: base64),
              let image = UIImage(data: data)
        else {
            return .unavailable("这站截不到帧：画面数据解不开")
        }
        return .captured(image)
    }

    func extractCaptions() async -> [String] {
        await extractCaptionDetails().all
    }

    func extractCaptionDetails() async -> BrowserCaptionDetails {
        let js = """
        (function() {
          \(primaryVideoJS)
          function clean(value) {
            return String(value || '')
              .replace(/<[^>]*>/g, ' ')
              .replace(/\\s+/g, ' ')
              .trim();
          }
          function pushUnique(list, seen, value, limit) {
            var text = clean(value).slice(0, 120);
            if (!text || seen[text] || list.length >= limit) return;
            seen[text] = true;
            list.push(text);
          }
          function cueText(cue) {
            if (!cue) return '';
            if (typeof cue.text === 'string') return cue.text;
            try {
              if (cue.getCueAsHTML) return cue.getCueAsHTML().textContent || '';
            } catch (e) {}
            return '';
          }

          var subtitles = [], seenSubtitles = {};
          var video = mozhiPrimaryVideo();
          if (video && video.textTracks) {
            for (var t = 0; t < video.textTracks.length; t++) {
              var track = video.textTracks[t];
              var active = track.activeCues;
              if (active && active.length) {
                for (var a = 0; a < active.length; a++) {
                  pushUnique(subtitles, seenSubtitles, cueText(active[a]), \(Self.captionLimit));
                }
              } else if (track.cues) {
                // Some players keep cues loaded without exposing
                // activeCues. Reading by timestamp does not alter
                // track.mode or what iuL sees.
                for (var c = 0; c < track.cues.length; c++) {
                  var cue = track.cues[c];
                  if (video.currentTime >= cue.startTime && video.currentTime < cue.endTime) {
                    pushUnique(subtitles, seenSubtitles, cueText(cue), \(Self.captionLimit));
                  }
                }
              }
            }
          }

          var danmaku = [], seenDanmaku = {};
          var selectors = [
            '.bpx-player-row-dm-wrap .bpx-player-dm',
            '.bilibili-player-video-danmaku .bili-danmaku-x-dm',
            '.bilibili-player-video-danmaku .bilibili-player-video-danmaku-item',
            '.bpx-player-dm',
            '.bili-danmaku-x-dm',
            '.danmaku-item',
            '.dm-item',
            '.danmaku-wrap .danmaku-item',
            '[class*="danmaku-item"]',
            '[class*="dm-item"]'
          ];
          function isVisible(el) {
            var r = el.getBoundingClientRect();
            if (r.width <= 0 || r.height <= 0) return false;
            if (r.right <= 0 || r.bottom <= 0 || r.left >= window.innerWidth || r.top >= window.innerHeight) return false;
            var style = window.getComputedStyle(el);
            return style.display !== 'none' && style.visibility !== 'hidden' && Number(style.opacity || 1) > 0;
          }
          for (var s = 0; s < selectors.length && danmaku.length < \(Self.danmakuLimit); s++) {
            var nodes = document.querySelectorAll(selectors[s]);
            for (var i = 0; i < nodes.length && danmaku.length < \(Self.danmakuLimit); i++) {
              if (isVisible(nodes[i])) {
                pushUnique(danmaku, seenDanmaku, nodes[i].innerText || nodes[i].textContent || '', \(Self.danmakuLimit));
              }
            }
          }
          return JSON.stringify({subtitles: subtitles, danmaku: danmaku});
        })()
        """
        guard let obj = await evaluateJSON(js) else {
            return BrowserCaptionDetails(subtitles: [], danmaku: [])
        }
        return BrowserCaptionDetails(
            subtitles: Array((obj["subtitles"] as? [String] ?? []).prefix(Self.captionLimit)),
            danmaku: Array((obj["danmaku"] as? [String] ?? []).prefix(Self.danmakuLimit)))
    }

    func mediaStatus() async -> BrowserMediaStatus {
        let js = """
        (function() {
          \(primaryVideoJS)
          var video = mozhiPrimaryVideo();
          if (!video) {
            return JSON.stringify({hasVideo: false, isPlaying: false, currentTime: 0, duration: null, isMuted: false, volume: 0});
          }
          return JSON.stringify({
            hasVideo: true,
            isPlaying: !video.paused && !video.ended && video.currentTime > 0,
            currentTime: video.currentTime || 0,
            duration: isFinite(video.duration) ? video.duration : null,
            isMuted: !!video.muted,
            volume: Number(video.volume || 0)
          });
        })()
        """
        guard let obj = await evaluateJSON(js) else {
            return BrowserMediaStatus(hasVideo: false, isPlaying: false, currentTime: 0, duration: nil, isMuted: false, volume: 0)
        }
        return BrowserMediaStatus(
            hasVideo: obj["hasVideo"] as? Bool ?? false,
            isPlaying: obj["isPlaying"] as? Bool ?? false,
            currentTime: (obj["currentTime"] as? NSNumber)?.doubleValue ?? 0,
            duration: (obj["duration"] as? NSNumber)?.doubleValue,
            isMuted: obj["isMuted"] as? Bool ?? false,
            volume: (obj["volume"] as? NSNumber)?.doubleValue ?? 0)
    }

    func audioLevel() async -> Double? {
        await audioStatus().level
    }

    /// WebAudio level probe with a hard safety rule: never call
    /// `createMediaElementSource` for cross-origin media that is
    /// not in CORS mode. Such a source can output silence and
    /// would steal iuL's normal video sound. In that case the
    /// result is `.unknown`, and the original audio path is left
    /// completely untouched.
    func audioStatus() async -> BrowserAudioStatus {
        let js = """
        return await (async function() {
          \(primaryVideoJS)
          function result(level, state, note) {
            return JSON.stringify({level: level, state: state, note: note});
          }
          async function sampleLevel(analyser) {
            var data = new Uint8Array(analyser.fftSize);
            var maxRMS = 0;
            for (var i = 0; i < 6; i++) {
              analyser.getByteTimeDomainData(data);
              var sum = 0;
              for (var j = 0; j < data.length; j++) {
                var sample = (data[j] - 128) / 128;
                sum += sample * sample;
              }
              var rms = Math.sqrt(sum / data.length);
              if (rms > maxRMS) maxRMS = rms;
              await new Promise(function(resolve) { setTimeout(resolve, 50); });
            }
            return maxRMS;
          }
          function stateForLevel(level) {
            return level > \(Self.audibleRMSThreshold) ? 'audible' : 'silent';
          }

          var video = mozhiPrimaryVideo();
          if (!video) return result(null, 'noVideo', '这页没有视频');
          if (video.paused || video.ended) return result(0, 'silent', '视频暂停中');
          if (video.muted || Number(video.volume || 0) === 0) return result(0, 'silent', '视频已静音');

          var existing = window.__mozhiAudioState;
          if (existing && existing.video === video && existing.analyser && existing.ctx) {
            try { await existing.ctx.resume(); } catch (e) {}
            if (existing.ctx.state !== 'running') {
              return result(null, 'unknown', '音频分析器暂时未运行');
            }
            var existingLevel = await sampleLevel(existing.analyser);
            return result(existingLevel, stateForLevel(existingLevel), 'WebAudio 电平检测');
          }

          var sourceURL = video.currentSrc || video.src || '';
          var sameOrigin = false;
          var safeScheme = false;
          try {
            var parsed = new URL(sourceURL, location.href);
            sameOrigin = parsed.origin === location.origin;
            safeScheme = parsed.protocol === 'blob:' || parsed.protocol === 'data:';
          } catch (e) {}
          var corsMode = typeof video.crossOrigin === 'string' && video.crossOrigin !== '';
          if (!sameOrigin && !safeScheme && !corsMode) {
            return result(null, 'unknown', '跨域视频未开启 CORS，未接管音频路径，测不到电平');
          }

          var AudioContextClass = window.AudioContext || window.webkitAudioContext;
          if (!AudioContextClass) return result(null, 'unknown', '浏览器不支持 WebAudio，未接管音频路径');
          var ctx;
          try {
            ctx = new AudioContextClass();
            await ctx.resume();
          } catch (e) {
            return result(null, 'unknown', '音频上下文启动失败，未接管音频路径');
          }
          if (ctx.state !== 'running') {
            try { await ctx.close(); } catch (e) {}
            return result(null, 'unknown', '音频上下文未获运行许可，未接管音频路径');
          }

          var source, analyser;
          try {
            source = ctx.createMediaElementSource(video);
            analyser = ctx.createAnalyser();
            analyser.fftSize = 1024;
            analyser.smoothingTimeConstant = 0.2;
            source.connect(analyser);
            analyser.connect(ctx.destination);
          } catch (e) {
            // If routing partially succeeded, preserve sound by
            // connecting the source straight to the destination.
            try { if (source) source.connect(ctx.destination); } catch (ignored) {}
            return result(null, 'unknown', '此视频的音频图不可分析，已保留声音路径');
          }
          window.__mozhiAudioState = {video: video, ctx: ctx, source: source, analyser: analyser};
          var level = await sampleLevel(analyser);
          return result(level, stateForLevel(level), 'WebAudio 电平检测');
        })();
        """
        guard let obj = await evaluateAsyncJSON(js) else {
            return BrowserAudioStatus(level: nil, state: .unknown, note: "声音状态检测失败，未接管音频路径")
        }
        let state = BrowserAudioState(rawValue: obj["state"] as? String ?? "") ?? .unknown
        return BrowserAudioStatus(
            level: (obj["level"] as? NSNumber)?.doubleValue,
            state: state,
            note: obj["note"] as? String ?? "")
    }

    // MARK: - True transcription (capture audio -> on-device whisper)

    ///「听听在说什么」: capture ~30 s of the primary video's
    /// audio in the page, decode and transcribe on-device.
    /// Degradation matrix, each layer honest: no video / DRM /
    /// CORS-blocked fetch / oversized stream / undecodable bytes
    /// / no whisper model (system fallback) / silent segment.
    func transcribeCurrentVideo() async -> BrowserTranscriptResult {
        guard !isTranscribing else {
            return BrowserTranscriptResult(
                text: lastTranscript, status: "正在听，稍等一下",
                windowText: "", engine: nil)
        }
        isTranscribing = true
        defer { isTranscribing = false }

        let capture: BrowserAudioCapture
        switch await captureAudioWindow() {
        case .failure(let reason):
            lastTranscriptStatus = reason
            return BrowserTranscriptResult(
                text: nil, status: reason, windowText: "", engine: nil)
        case .success(let value):
            capture = value
        }
        let outcome = await TranscribeService.shared.transcribeAudio(
            data: capture.data, format: capture.format)
        if let text = outcome.text {
            lastTranscript = text
            let truncNote = capture.truncated ? "（音频超上限，只转了前一部分）" : ""
            lastTranscriptStatus = "\(capture.windowText)\(truncNote) · \(outcome.engine ?? "")"
            return BrowserTranscriptResult(
                text: text, status: lastTranscriptStatus,
                windowText: capture.windowText, engine: outcome.engine)
        }
        lastTranscriptStatus = outcome.note
        return BrowserTranscriptResult(
            text: nil, status: outcome.note,
            windowText: capture.windowText, engine: nil)
    }

    private enum AudioCaptureOutcome {
        case success(BrowserAudioCapture)
        case failure(String)
    }

    /// JS audio capture. Pure HLS helpers sit between the
    /// MOZHI-HLS-TEST markers so they can be unit-tested under
    /// node with a fake DOM/fetch. Fetch runs in the page's own
    /// origin context: same-origin and CORS-enabled CDNs work;
    /// a CORS rejection is reported, never bypassed. Only the
    /// currently playing page's audio is touched, one window at
    /// a time, capped at `transcribeMaxBytes`.
    private func captureAudioWindow() async -> AudioCaptureOutcome {
        let js = """
        return await (async function() {
          \(primaryVideoJS)
          function fail(status, message) {
            return JSON.stringify({status: status, message: message});
          }
          var MAXBYTES = \(Self.transcribeMaxBytes);
          var WINDOW = \(Self.transcribeWindowSeconds);
          function fmtTime(sec) {
            sec = Math.max(0, Math.floor(sec || 0));
            var m = Math.floor(sec / 60), s = sec % 60;
            return (m < 10 ? '0' : '') + m + ':' + (s < 10 ? '0' : '') + s;
          }
          // MOZHI-HLS-TEST-BEGIN
          function mozhiAbs(url, base) {
            try { return new URL(url, base).href; } catch (e) { return url; }
          }
          function mozhiParseMaster(text, base) {
            var lines = String(text || '').split(/\\r?\\n/);
            var audioURI = null, variants = [];
            for (var i = 0; i < lines.length; i++) {
              var line = lines[i].trim();
              if (line.indexOf('#EXT-X-MEDIA:') === 0 && /TYPE=AUDIO/i.test(line)) {
                var m = line.match(/URI="([^"]+)"/i);
                if (m) audioURI = mozhiAbs(m[1], base);
              } else if (line.indexOf('#EXT-X-STREAM-INF:') === 0) {
                var bw = 0, codecs = '';
                var bm = line.match(/BANDWIDTH=(\\d+)/i);
                if (bm) bw = parseInt(bm[1], 10) || 0;
                var cm = line.match(/CODECS="([^"]+)"/i);
                if (cm) codecs = cm[1].toLowerCase();
                for (var j = i + 1; j < lines.length; j++) {
                  var next = lines[j].trim();
                  if (next && next.charAt(0) !== '#') {
                    variants.push({uri: mozhiAbs(next, base), bandwidth: bw, codecs: codecs});
                    break;
                  }
                }
              }
            }
            return {audioURI: audioURI, variants: variants};
          }
          function mozhiPickVariant(master) {
            if (master.audioURI) return master.audioURI;
            if (!master.variants.length) return null;
            var withAudio = master.variants.filter(function(v) {
              return v.codecs.indexOf('mp4a') >= 0 || v.codecs.indexOf('aac') >= 0 || v.codecs === '';
            });
            var pool = withAudio.length ? withAudio : master.variants;
            pool.sort(function(a, b) { return a.bandwidth - b.bandwidth; });
            return pool[0].uri;
          }
          function mozhiParseMedia(text, base) {
            var lines = String(text || '').split(/\\r?\\n/);
            var segments = [], initURI = null, pendingDuration = null, isLive = true;
            for (var i = 0; i < lines.length; i++) {
              var line = lines[i].trim();
              if (line.indexOf('#EXT-X-MAP:') === 0) {
                var m = line.match(/URI="([^"]+)"/i);
                if (m) initURI = mozhiAbs(m[1], base);
              } else if (line.indexOf('#EXTINF:') === 0) {
                pendingDuration = parseFloat(line.slice(8)) || 0;
              } else if (line.indexOf('#EXT-X-ENDLIST') === 0) {
                isLive = false;
              } else if (line && line.charAt(0) !== '#') {
                segments.push({uri: mozhiAbs(line, base), duration: pendingDuration || 0});
                pendingDuration = null;
              }
            }
            return {segments: segments, initURI: initURI, isLive: isLive};
          }
          function mozhiSelectWindow(media, currentTime, windowSeconds) {
            var segs = media.segments;
            if (!segs.length) return {segments: [], startTime: 0, endTime: 0};
            var total = 0, starts = [];
            for (var i = 0; i < segs.length; i++) { starts.push(total); total += segs[i].duration; }
            var endTime, startTime;
            if (!media.isLive && total > 0) {
              endTime = Math.min(Math.max(currentTime || 0, 0), total);
              if (endTime <= 0) endTime = total;
              startTime = Math.max(0, endTime - windowSeconds);
            } else {
              endTime = total;
              startTime = Math.max(0, total - windowSeconds);
            }
            var picked = [];
            for (var j = 0; j < segs.length; j++) {
              var segStart = starts[j], segEnd = segStart + segs[j].duration;
              if (segEnd > startTime && segStart < endTime) picked.push(segs[j]);
            }
            if (!picked.length) picked = [segs[segs.length - 1]];
            return {segments: picked, startTime: startTime, endTime: endTime};
          }
          function mozhiConcatBase64(chunks, maxBytes) {
            var total = 0, truncated = false;
            for (var i = 0; i < chunks.length; i++) {
              if (total + chunks[i].length > maxBytes) { truncated = true; break; }
              total += chunks[i].length;
            }
            if (total === 0) return {base64: '', bytes: 0, truncated: truncated};
            var merged = new Uint8Array(total), offset = 0;
            for (var j = 0; j < chunks.length; j++) {
              if (offset + chunks[j].length > total) break;
              merged.set(chunks[j], offset);
              offset += chunks[j].length;
            }
            var binary = '', CHUNK = 0x8000;
            for (var k = 0; k < merged.length; k += CHUNK) {
              binary += String.fromCharCode.apply(null, merged.subarray(k, k + CHUNK));
            }
            return {base64: btoa(binary), bytes: total, truncated: truncated};
          }
          // MOZHI-HLS-TEST-END

          var video = mozhiPrimaryVideo();
          if (!video) return fail('no-video', '这页没有能抓音频的视频');
          if (video.mediaKeys) return fail('drm', '这站是加密播放（DRM），抓不到音频流');
          var currentTime = video.currentTime || 0;
          var duration = isFinite(video.duration) ? video.duration : 0;

          var candidates = [];
          function addCand(u) { if (u && candidates.indexOf(u) < 0) candidates.push(u); }
          addCand(video.currentSrc);
          addCand(video.src);
          var sources = video.querySelectorAll('source');
          for (var s = 0; s < sources.length; s++) addCand(sources[s].src);
          try {
            var entries = performance.getEntriesByType('resource');
            for (var e = entries.length - 1; e >= 0; e--) {
              var name = entries[e].name || '';
              if (/\\.(m3u8|mpd|m4s|mp4|m4a|aac|mp3)(\\?|$)/i.test(name)) addCand(name);
            }
          } catch (e) {}

          async function fetchText(url) {
            try {
              var r = await fetch(url, {credentials: 'include'});
              if (r.ok) return await r.text();
            } catch (e) {}
            var r2 = await fetch(url, {credentials: 'omit'});
            if (!r2.ok) throw new Error('HTTP ' + r2.status);
            return await r2.text();
          }
          async function fetchBytes(url, rangeHeader) {
            var opts = {credentials: 'include'};
            if (rangeHeader) opts.headers = {Range: rangeHeader};
            try {
              var r = await fetch(url, opts);
              if (r.ok || r.status === 206) return {buf: new Uint8Array(await r.arrayBuffer()), status: r.status, headers: r.headers};
            } catch (e) {}
            opts.credentials = 'omit';
            var r2 = await fetch(url, opts);
            if (!r2.ok && r2.status !== 206) throw new Error('HTTP ' + r2.status);
            return {buf: new Uint8Array(await r2.arrayBuffer()), status: r2.status, headers: r2.headers};
          }
          function okResult(base64, format, windowText, truncated) {
            return JSON.stringify({status: 'ok', base64: base64, format: format, windowText: windowText, truncated: !!truncated});
          }

          // --- HLS path ---
          var hlsCandidates = candidates.filter(function(u) { return /\\.m3u8(\\?|$)/i.test(u); });
          var lastError = '';
          for (var h = 0; h < hlsCandidates.length; h++) {
            try {
              var playlistURL = hlsCandidates[h];
              var text = await fetchText(playlistURL);
              var mediaURL = playlistURL;
              if (text.indexOf('#EXT-X-STREAM-INF') >= 0) {
                var picked = mozhiPickVariant(mozhiParseMaster(text, playlistURL));
                if (!picked) { lastError = '播放列表里没有可用音轨'; continue; }
                mediaURL = picked;
                text = await fetchText(mediaURL);
              }
              var media = mozhiParseMedia(text, mediaURL);
              var win = mozhiSelectWindow(media, currentTime, WINDOW);
              if (!win.segments.length) { lastError = '播放列表里没有分片'; continue; }
              var chunks = [];
              if (media.initURI) {
                var init = await fetchBytes(media.initURI);
                chunks.push(init.buf);
              }
              for (var g = 0; g < win.segments.length; g++) {
                var seg = await fetchBytes(win.segments[g].uri);
                chunks.push(seg.buf);
              }
              var merged = mozhiConcatBase64(chunks, MAXBYTES);
              if (!merged.bytes) { lastError = '音频分片超过 8MB 上限'; continue; }
              var format = media.initURI ? 'hls-fmp4' : 'hls-ts';
              var windowText = '最近约 ' + Math.round(win.endTime - win.startTime) + ' 秒（' + fmtTime(win.startTime) + '–' + fmtTime(win.endTime) + '）';
              return okResult(merged.base64, format, windowText, merged.truncated);
            } catch (e) {
              lastError = String((e && e.message) || e || '抓取失败');
            }
          }

          // --- DASH / m4s segment path (e.g. Bilibili MSE) ---
          var m4sCandidates = candidates.filter(function(u) { return /\\.m4s(\\?|$)/i.test(u); });
          if (m4sCandidates.length) {
            try {
              var audioFirst = m4sCandidates.filter(function(u) { return /audio/i.test(u); });
              var target = (audioFirst.length ? audioFirst : m4sCandidates)[0];
              var head = await fetchBytes(target, 'bytes=0-0');
              var range = head.headers.get('Content-Range') || '';
              var totalMatch = range.match(/\\/(\\d+)$/);
              var totalBytes = totalMatch ? parseInt(totalMatch[1], 10) : 0;
              var initChunk = await fetchBytes(target, 'bytes=0-262143');
              var chunks2 = [initChunk.buf];
              var winStart = Math.max(0, currentTime - WINDOW);
              if (totalBytes > 0 && duration > 0) {
                var bytesPerSec = totalBytes / duration;
                var from = Math.max(262144, Math.floor(winStart * bytesPerSec));
                var to = Math.min(totalBytes - 1, Math.floor(currentTime * bytesPerSec));
                if (to > from) {
                  var body = await fetchBytes(target, 'bytes=' + from + '-' + to);
                  chunks2.push(body.buf);
                }
              }
              var merged2 = mozhiConcatBase64(chunks2, MAXBYTES);
              if (merged2.bytes > 262144) {
                return okResult(merged2.base64, 'm4s', '最近约 ' + WINDOW + ' 秒（' + fmtTime(winStart) + '–' + fmtTime(currentTime) + '）', merged2.truncated);
              }
              lastError = '这站的音频分片拼不出完整窗口';
            } catch (e) {
              lastError = String((e && e.message) || e || '分片抓取失败');
            }
          }

          // --- Progressive mp4/m4a/aac/mp3 path ---
          var progressive = candidates.filter(function(u) { return /\\.(mp4|m4a|aac|mp3)(\\?|$)/i.test(u); });
          for (var p = 0; p < progressive.length; p++) {
            try {
              var url = progressive[p];
              var ext = (url.match(/\\.(mp4|m4a|aac|mp3)/i) || [])[1].toLowerCase();
              var probe = await fetchBytes(url, 'bytes=0-0');
              var cr = probe.headers.get('Content-Range') || '';
              var tm = cr.match(/\\/(\\d+)$/);
              var total = tm ? parseInt(tm[1], 10) : 0;
              if (total > 0 && total <= MAXBYTES) {
                var whole = await fetchBytes(url);
                var mw = mozhiConcatBase64([whole.buf], MAXBYTES);
                return okResult(mw.base64, ext, '整段音频（' + fmtTime(0) + '–' + fmtTime(duration) + '）', mw.truncated);
              }
              if (total > 0 && duration > 0) {
                var bps = total / duration;
                var wStart = Math.max(0, currentTime - WINDOW);
                var fromB = Math.floor(wStart * bps);
                var toB = Math.min(total - 1, Math.floor(currentTime * bps));
                var part = await fetchBytes(url, 'bytes=' + fromB + '-' + toB);
                if (part.status === 200 && part.buf.length > MAXBYTES) {
                  lastError = '这站不支持分段抓取，整段音频太大';
                  continue;
                }
                var mp = mozhiConcatBase64([part.buf], MAXBYTES);
                if (mp.bytes) {
                  return okResult(mp.base64, ext, '最近约 ' + WINDOW + ' 秒（' + fmtTime(wStart) + '–' + fmtTime(currentTime) + '）', mp.truncated);
                }
              }
              lastError = '这站的音频地址抓不到可用字节段';
            } catch (e) {
              lastError = String((e && e.message) || e || '抓取失败');
            }
          }

          if (!hlsCandidates.length && !m4sCandidates.length && !progressive.length) {
            return fail('no-stream', '这页没找到能抓的音频流（播放器可能用了加密或私有协议）');
          }
          return fail('cors', '这站抓不到音频流：' + (lastError || '跨域被挡') );
        })();
        """
        guard let obj = await evaluateAsyncJSON(js) else {
            return .failure("抓音频失败：页面没有返回结果")
        }
        guard obj["status"] as? String == "ok",
              let base64 = obj["base64"] as? String,
              let data = Data(base64Encoded: base64), !data.isEmpty
        else {
            return .failure(obj["message"] as? String ?? "抓音频失败")
        }
        return .success(BrowserAudioCapture(
            data: data,
            format: obj["format"] as? String ?? "mp4",
            windowText: obj["windowText"] as? String ?? "最近约 30 秒",
            truncated: obj["truncated"] as? Bool ?? false))
    }

    func scroll(by dy: CGFloat) async {
        _ = await evaluateString(
            "window.scrollBy({top: \(Int(dy)), behavior: 'smooth'}); 'ok'")
    }

    // MARK: - Clicking (strong action, confirmed by iuL)

    func clickText(_ text: String) async -> Bool {
        // A click changes page/account state, so it waits for
        // iuL's explicit confirmation, mirroring the PC agent's
        // strong-confirm rule. The view observes pendingClickText.
        let approved = await withCheckedContinuation { continuation in
            clickContinuation = continuation
            pendingClickText = text
        }
        pendingClickText = nil
        clickContinuation = nil
        guard approved else { return false }

        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
        let js = """
        (function() {
          var target = '\(escaped)'.trim().replace(/\\s+/g, ' ');
          var nodes = document.querySelectorAll('a, button, [role="button"], input[type="submit"], input[type="button"]');
          for (var i = 0; i < nodes.length; i++) {
            var el = nodes[i];
            var label = (el.innerText || el.value || el.getAttribute('aria-label') || '')
              .trim().replace(/\\s+/g, ' ');
            if (label && label.indexOf(target) !== -1) {
              el.scrollIntoView({block: 'center'});
              el.click();
              return 'clicked';
            }
          }
          return 'notfound';
        })()
        """
        return await evaluateString(js) == "clicked"
    }

    /// Called by the view's confirmation dialog. Guarded so a
    /// dialog dismissal racing a button tap cannot resume twice.
    func resolvePendingClick(approved: Bool) {
        guard let continuation = clickContinuation else { return }
        clickContinuation = nil
        continuation.resume(returning: approved)
    }

    // MARK: - Internals

    private func evaluateString(_ js: String) async -> String? {
        do {
            let result = try await webView.evaluateJavaScript(js)
            return result as? String
        } catch {
            return nil
        }
    }

    private func evaluateJSON(_ js: String) async -> [String: Any]? {
        guard let json = await evaluateString(js),
              let data = json.data(using: .utf8)
        else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return object as? [String: Any]
    }

    /// Async JS path for WebAudio setup/sampling. Runs in the
    /// page content world so `window.__mozhiAudioState` persists
    /// on the actual page between probes.
    private func evaluateAsyncString(_ js: String) async -> String? {
        do {
            let result = try await webView.callAsyncJavaScript(
                js, arguments: [:], in: nil, contentWorld: .page)
            return result as? String
        } catch {
            return nil
        }
    }

    private func evaluateAsyncJSON(_ js: String) async -> [String: Any]? {
        guard let json = await evaluateAsyncString(js),
              let data = json.data(using: .utf8)
        else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return object as? [String: Any]
    }

    private func bindPublishers() {
        webView.publisher(for: \.estimatedProgress)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.estimatedProgress = $0 }
            .store(in: &cancellables)
        webView.publisher(for: \.title)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.pageTitle = $0 ?? "" }
            .store(in: &cancellables)
        webView.publisher(for: \.url)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.urlString = $0?.absoluteString ?? "" }
            .store(in: &cancellables)
        webView.publisher(for: \.isLoading)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.isLoading = $0 }
            .store(in: &cancellables)
        webView.publisher(for: \.canGoBack)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.canGoBack = $0 }
            .store(in: &cancellables)
        webView.publisher(for: \.canGoForward)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.canGoForward = $0 }
            .store(in: &cancellables)
    }
}

extension BrowserTool: WKNavigationDelegate {
    // Load failures surface through isLoading/progress publishers;
    // the page itself shows the error. No retry logic here: iuL
    // is holding the phone and can tap reload. Delegate callbacks
    // arrive on the main thread, but the requirements are
    // nonisolated, so hop back to the main actor explicitly.
    nonisolated func webView(_ webView: WKWebView,
                             didFailProvisionalNavigation navigation: WKNavigation!,
                             withError error: Error) {
        Task { @MainActor [weak self] in self?.estimatedProgress = 0 }
    }

    nonisolated func webView(_ webView: WKWebView,
                             didFail navigation: WKNavigation!,
                             withError error: Error) {
        Task { @MainActor [weak self] in self?.estimatedProgress = 0 }
    }
}
