import Foundation
import AVFoundation

/// Her spoken voice on the phone: AVSpeechSynthesizer with a
/// Chinese female voice at the finalized pacing (PC Fish rhythm:
/// natural pace, then x1.08 — here rate = default x 1.08).
/// Only the spoken text is read; think content never reaches
/// this service (ThinkFilter separates it upstream). The local
/// cloned voice replaces the system voice in a later round.
@MainActor
final class SpeechOutputService: ObservableObject {
    static let shared = SpeechOutputService()

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: enabledKey)
            if !isEnabled { stop() }
        }
    }
    @Published private(set) var isSpeaking = false

    private let enabledKey = "readAloudEnabled"
    private let synthesizer = AVSpeechSynthesizer()
    private let delegateBox = SynthesizerDelegate()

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
        let utterance = AVSpeechUtterance(string: cleaned)
        utterance.voice = Self.chineseFemaleVoice()
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.08
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    func stop() {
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
