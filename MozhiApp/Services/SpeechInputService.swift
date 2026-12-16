import Foundation
import Speech
import AVFoundation

/// Voice input: SFSpeechRecognizer (zh-CN) over AVAudioEngine.
/// Transcribed text fills the composer and is never auto-sent —
/// the same rule as the PC mic button. Recording auto-stops at
/// 30 seconds, matching the PC behavior.
@MainActor
final class SpeechInputService: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var transcript = ""
    @Published private(set) var errorLine: String?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var stopTimer: Timer?

    func toggle() {
        if isRecording {
            stop()
        } else {
            Task { await start() }
        }
    }

    func start() async {
        errorLine = nil
        let speechOK = await requestSpeechAuthorization()
        guard speechOK else {
            errorLine = "语音识别没授权。去设置里允许莫栀用语音识别。"
            return
        }
        let micOK = await requestMicPermission()
        guard micOK else {
            errorLine = "麦克风没授权。去设置里允许莫栀用麦克风。"
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            errorLine = "语音识别暂时不可用（离线中文识别包可能没下好）。"
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition {
                request.requiresOnDeviceRecognition = true
            }
            self.request = request

            let input = audioEngine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                request.append(buffer)
            }
            audioEngine.prepare()
            try audioEngine.start()

            transcript = ""
            isRecording = true
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let result {
                        self.transcript = result.bestTranscription.formattedString
                        if result.isFinal { self.stop() }
                    }
                    if let error, self.isRecording {
                        if self.transcript.isEmpty {
                            self.errorLine = "语音识别没听清（\(error.localizedDescription)），再试一次。"
                        }
                        self.stop()
                    }
                }
            }
            stopTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in self?.stop() }
            }
        } catch {
            errorLine = "录音没起来：\(error.localizedDescription)"
            teardown()
        }
    }

    func stop() {
        guard isRecording else { return }
        isRecording = false
        stopTimer?.invalidate()
        stopTimer = nil
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        teardown()
    }

    private func teardown() {
        request = nil
        task = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func requestSpeechAuthorization() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
    }

    private func requestMicPermission() async -> Bool {
        // AVAudioApplication.requestRecordPermission is a class
        // method (iOS 17+); calling it on .shared is a compile
        // error. The completion may fire off the main thread,
        // but resuming the continuation returns execution to
        // this @MainActor class, so state updates stay on main.
        await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { granted in
                cont.resume(returning: granted)
            }
        }
    }
}
