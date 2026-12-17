import Foundation
import AVFoundation
import CryptoKit

/// Her cloned voice through the Fish Audio API (声音 layer):
/// online synthesis with the `s3-pro-free` model and her clone
/// reference id, played back at the finalized 1.08 pace via
/// AVAudioUnitTimePitch (the on-device equivalent of the PC
/// ffmpeg atempo=1.08). Synthesized chunks are cached (newest
/// 20) so repeated lines replay instantly and offline.
///
/// The API key and the clone reference id are typed by iuL in
/// Settings and kept in the Keychain — neither is compiled
/// into the app. Any failure (no key, offline, HTTP error)
/// returns false and SpeechOutputService falls back to the
/// system Chinese female voice, honestly labeled in Settings.
@MainActor
final class FishSpeechService: ObservableObject {
    static let shared = FishSpeechService()

    @Published private(set) var isPlaying = false
    @Published private(set) var lastError: String?

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private var engineReady = false
    private var playGeneration = 0
    private var pendingBuffers = 0

    private init() {}

    var isConfigured: Bool {
        KeychainStore.get(.fishAPIKey) != nil
            && KeychainStore.get(.fishReferenceID) != nil
    }

    var statusLine: String {
        if KeychainStore.get(.fishAPIKey) == nil {
            return "Fish 还没填 API Key，现在念的是系统女声。"
        }
        if KeychainStore.get(.fishReferenceID) == nil {
            return "Fish 还差克隆音色 ID，现在念的是系统女声。"
        }
        if let lastError {
            return "Fish 克隆音色已配好，上次没念成（\(lastError)），临时用系统女声。"
        }
        return "Fish 克隆音色已配好，她的回话用她自己的声音念。"
    }

    // MARK: - Playback

    /// Synthesizes and plays the text chunk by chunk (Fish
    /// segments stay ≤300 chars). Returns false when nothing
    /// could be played, so the caller can fall back.
    func play(_ text: String) async -> Bool {
        guard let apiKey = KeychainStore.get(.fishAPIKey),
              let referenceID = KeychainStore.get(.fishReferenceID) else {
            return false
        }
        stop()
        playGeneration += 1
        let generation = playGeneration
        let chunks = Self.chunks(of: text)
        guard !chunks.isEmpty else { return false }

        var files: [URL] = []
        for chunk in chunks {
            if generation != playGeneration { return false }
            if let cached = cachedFile(text: chunk, referenceID: referenceID) {
                files.append(cached)
                continue
            }
            guard let data = await synthesize(chunk, apiKey: apiKey,
                                              referenceID: referenceID) else {
                return false
            }
            guard let saved = saveToCache(data, text: chunk,
                                          referenceID: referenceID) else {
                return false
            }
            files.append(saved)
        }
        guard generation == playGeneration else { return false }
        return playFiles(files, generation: generation)
    }

    func stop() {
        playGeneration += 1
        if player.isPlaying { player.stop() }
        pendingBuffers = 0
        isPlaying = false
    }

    private func playFiles(_ files: [URL], generation: Int) -> Bool {
        guard prepareEngine() else { return false }
        let targetFormat = engine.mainMixerNode.outputFormat(forBus: 0)
        var buffers: [AVAudioPCMBuffer] = []
        for file in files {
            guard let raw = Self.pcmBuffer(from: file),
                  let buffer = Self.convert(raw, to: targetFormat) else { return false }
            buffers.append(buffer)
        }
        guard !buffers.isEmpty else { return false }
        pendingBuffers = buffers.count
        isPlaying = true
        for buffer in buffers {
            player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, generation == self.playGeneration else { return }
                    self.pendingBuffers -= 1
                    if self.pendingBuffers <= 0 {
                        self.isPlaying = false
                    }
                }
            }
        }
        if !engine.isRunning {
            try? engine.start()
        }
        player.play()
        return true
    }

    private func prepareEngine() -> Bool {
        if engineReady { return true }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
        } catch {
            lastError = "音频会话开不起来"
            return false
        }
        timePitch.rate = 1.08
        engine.attach(player)
        engine.attach(timePitch)
        // Connect with the mixer's format; buffers carry their
        // own format and the player converts on schedule.
        let format = engine.mainMixerNode.outputFormat(forBus: 0)
        engine.connect(player, to: timePitch, format: format)
        engine.connect(timePitch, to: engine.mainMixerNode, format: format)
        engineReady = true
        return true
    }

    private static func pcmBuffer(from fileURL: URL) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: fileURL) else { return nil }
        let format = file.processingFormat
        guard file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(file.length)) else {
            return nil
        }
        do {
            try file.read(into: buffer)
            return buffer
        } catch {
            return nil
        }
    }

    /// Converts a decoded buffer to the mixer format so the
    /// player node's connection format always matches what is
    /// scheduled (Fish MP3s decode at their own rate/channels).
    private static func convert(_ buffer: AVAudioPCMBuffer,
                                to targetFormat: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffer.format == targetFormat { return buffer }
        guard let converter = AVAudioConverter(from: buffer.format, to: targetFormat) else {
            return nil
        }
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat,
                                            frameCapacity: capacity) else {
            return nil
        }
        var fed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, outStatus in
            if fed {
                outStatus.pointee = .endOfStream
                return nil
            }
            fed = true
            outStatus.pointee = .haveData
            return buffer
        }
        return error == nil ? output : nil
    }

    // MARK: - Synthesis

    private func synthesize(_ text: String, apiKey: String,
                            referenceID: String) async -> Data? {
        for _ in 0..<2 {
            if let data = await synthesizeOnce(text, apiKey: apiKey,
                                               referenceID: referenceID) {
                lastError = nil
                return data
            }
        }
        return nil
    }

    private func synthesizeOnce(_ text: String, apiKey: String,
                                referenceID: String) async -> Data? {
        guard let url = URL(string: "https://api.fish.audio/v1/tts") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("s3-pro-free", forHTTPHeaderField: "model")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 30
        let body: [String: Any] = [
            "text": text,
            "reference_id": referenceID,
            "format": "mp3"
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                lastError = "Fish 响应看不懂"
                return nil
            }
            guard http.statusCode == 200 else {
                lastError = "Fish 返回 \(http.statusCode)"
                return nil
            }
            guard data.count > 1024 else {
                lastError = "Fish 回的音频太小"
                return nil
            }
            return data
        } catch {
            lastError = "连不上 Fish（\(error.localizedDescription)）"
            return nil
        }
    }

    /// Splits spoken text into ≤280-char chunks on sentence
    /// boundaries (Fish segments stay ≤300 chars).
    static func chunks(of text: String) -> [String] {
        let limit = 280
        var result: [String] = []
        var current = ""
        for sentence in text.split(whereSeparator: { "。！？!?…\n".contains($0) }) {
            let piece = String(sentence).trimmingCharacters(in: .whitespaces)
            guard !piece.isEmpty else { continue }
            if current.count + piece.count + 1 > limit, !current.isEmpty {
                result.append(current)
                current = piece
            } else {
                current = current.isEmpty ? piece : current + "。" + piece
            }
            while current.count > limit {
                result.append(String(current.prefix(limit)))
                current = String(current.dropFirst(limit))
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    // MARK: - Cache (newest 20)

    private var cacheDirectory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory,
                                                 in: .userDomainMask)[0]
        return documents.appendingPathComponent("TTSCache", isDirectory: true)
    }

    private func cacheKey(text: String, referenceID: String) -> String {
        let digest = SHA256.hash(data: Data((referenceID + "\n" + text).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func cachedFile(text: String, referenceID: String) -> URL? {
        let url = cacheDirectory
            .appendingPathComponent(cacheKey(text: text, referenceID: referenceID) + ".mp3")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func saveToCache(_ data: Data, text: String,
                             referenceID: String) -> URL? {
        try? FileManager.default.createDirectory(at: cacheDirectory,
                                                 withIntermediateDirectories: true)
        let url = cacheDirectory
            .appendingPathComponent(cacheKey(text: text, referenceID: referenceID) + ".mp3")
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            lastError = "缓存写不进去"
            return nil
        }
        pruneCache()
        return url
    }

    private func pruneCache() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let sorted = files.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            return a > b
        }
        for file in sorted.dropFirst(20) {
            try? fm.removeItem(at: file)
        }
    }
}
