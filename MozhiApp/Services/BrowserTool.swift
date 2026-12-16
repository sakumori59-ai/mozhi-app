import Foundation
import UIKit
import WebKit
import Combine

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

    /// Compact text form for the chat engine. The frame itself is
    /// intentionally not base64-encoded into a text prompt; it is
    /// available to the UI and to a future vision-capable engine.
    func engineContext(maxTextLength: Int = 2000) -> String {
        let clippedText = String(text.prefix(maxTextLength))
        let captionText = captions.isEmpty ? "无" : captions.joined(separator: " / ")
        let danmakuText = danmaku.isEmpty ? "无" : danmaku.joined(separator: " / ")
        let levelText = audioLevel.map { String(format: "%.3f", $0) } ?? "测不到"
        return """
        [浏览器页面]
        标题：\(title)
        地址：\(url)
        正文：\(clippedText)
        当前字幕：\(captionText)
        可见弹幕：\(danmakuText)
        声音：\(audioState.displayText)（电平 \(levelText)；\(audioNote)）
        视频画面：\(videoFrameStatus)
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
            videoFrameStatus: frameResult?.statusText ?? "未抓帧（点「看看画面」时才抓）")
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
            videoFrameStatus: frameResult?.statusText ?? "未抓帧（点「看看画面」时才抓）")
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
