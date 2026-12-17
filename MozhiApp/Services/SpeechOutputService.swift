import Foundation
import AVFoundation

/// Her spoken voice on the phone. Preferred: her Fish Audio
/// clone voice (online synthesis, cached, 1.08 pace via
/// time-pitch). Fallback: AVSpeechSynthesizer with a Chinese
/// female voice at the same finalized pacing. Settings shows
/// which voice is actually in use. Only the spoken text is
/// read; think content never reaches this service
/// (ThinkFilter separates it upstream).
@MainActor
final class SpeechOutputService: ObservableObject {
    static let shared = SpeechOutputService()

    enum VoiceKind {
        case fishClone
        case system
    }

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: enabledKey)
            if !isEnabled { stop() }
        }
    }
    @Published private(set) var isSpeaking = false
    /// Which voice spoke (or would speak) most recently.
    @Published private(set) var currentVoice: VoiceKind = .system

    private let enabledKey = "readAloudEnabled"
    private let synthesizer = AVSpeechSynthesizer()
    private let delegateBox = SynthesizerDelegate()
    private let fish = FishSpeechService.shared
    private var speakTask: Task<Void, Never>?

    var voiceStatusLine: String {
        if fish.isConfigured {
            return currentVoice == .fishClone
                ? "当前声音：她的 Fish 克隆音色。"
                : "当前声音：系统女声（Fish 已配好，下次朗读先试克隆音色）。"
        }
        return "当前声音：系统女声。填好 Fish API Key 和克隆音色 ID 后自动换她的声音。"
    }

    private init() {
        isEnabled = UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
        delegateBox.onFinish = { [weak self] in
            Task { @MainActor [weak self] in self?.isSpeaking = false }
        }
        synthesizer.delegate = delegateBox
    }

    func speak(_ text: String) {
        guard isEnabled else { return }
        let cleaned = Self.cleanForSpeech(text)
        guard !cleaned.isEmpty else { return }
        stop()
        if fish.isConfigured {
            isSpeaking = true
            speakTask = Task { [weak self] in
                guard let self else { return }
                if await fish.play(cleaned) {
                    currentVoice = .fishClone
                    // Fish owns isPlaying; mirror its end.
                    while fish.isPlaying, !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 200_000_000)
                    }
                    if !Task.isCancelled { isSpeaking = false }
                } else {
                    currentVoice = .system
                    speakWithSystemVoice(cleaned)
                }
            }
        } else {
            currentVoice = .system
            speakWithSystemVoice(cleaned)
        }
    }

    private func speakWithSystemVoice(_ cleaned: String) {
        let utterance = AVSpeechUtterance(string: cleaned)
        utterance.voice = Self.chineseFemaleVoice()
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.08
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    func stop() {
        speakTask?.cancel()
        speakTask = nil
        fish.stop()
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
    }

    /// Prefer a zh-CN female voice when the system offers one
    /// (Tingting on iOS); fall back to the default zh-CN voice.
    private static func chineseFemaleVoice() -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("zh") }
        if let female = voices.first(where: { $0.gender == .female }) {
            return female
        }
        return AVSpeechSynthesisVoice(language: "zh-CN") ?? voices.first
    }

    /// Speech hygiene: his name is read "sAiu" (the L is silent,
    /// set 2026-12-15), markdown marks are dropped.
    static func cleanForSpeech(_ text: String) -> String {
        var cleaned = text
        cleaned = cleaned.replacingOccurrences(of: "sAiuL", with: "sAiu")
        cleaned = cleaned.replacingOccurrences(of: "**", with: "")
        cleaned = cleaned.replacingOccurrences(of: "`", with: "")
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// AVSpeechSynthesizerDelegate needs an NSObject; keep it separate
/// so the service itself stays a plain ObservableObject.
private final class SynthesizerDelegate: NSObject, AVSpeechSynthesizerDelegate {
    var onFinish: (() -> Void)?
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        onFinish?()
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        onFinish?()
    }
}
