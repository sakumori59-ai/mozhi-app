import Foundation
import AVFoundation
import CoreML
import CryptoKit

/// Her local cloned voice (本地音色): the PC GPT-SoVITS
/// zero-shot clone (reference rvc-01.wav, the 11438 gateway
/// setup iuL approved on the PC) exported by DeepSeek round 51
/// into an on-device voice pack. Synthesis runs fully offline:
/// text -> phoneme ids (pack table) -> T2S semantic tokens ->
/// SoVITS decoder -> PCM, played at the finalized 1.08 pace.
///
/// The pack contract is fixed by the round-51 card §5:
/// manifest.json (format "mozhi-voice-pack") declares the
/// engine ("coreml" | "onnx"), model files, BERT mode
/// ("zeros" | "model"), T2S mode ("full" | "step") and the
/// tensor names/shapes below. Reference conditioning (prompt
/// semantic, reference mel, speaker) is baked into the exported
/// graphs on the PC; the phone only feeds text-side tensors.
///
/// Read-aloud priority (SpeechOutputService): local pack >
/// Fish online clone > system voice. Any failure here returns
/// false and the next voice takes over, honestly labeled.
@MainActor
final class VoicePackService: ObservableObject {
    static let shared = VoicePackService()

    @Published private(set) var statusLine = "本地音色包还没导入。现在念的是 Fish 克隆音色或系统女声。"
    @Published private(set) var isReady = false
    @Published private(set) var isSynthesizing = false
    @Published private(set) var isPlaying = false
    @Published private(set) var lastError: String?

    private(set) var manifest: VoicePackManifest?
    private var phonemeEntries: [PhonemeEntry] = []
    private var runner: VoiceModelRunner?

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private var engineReady = false
    private var playGeneration = 0
    private var pendingBuffers = 0

    private init() {
        refresh()
    }

    // MARK: - Pack location & state

    var packDirectory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory,
                                                 in: .userDomainMask)[0]
        return documents.appendingPathComponent("VoicePack", isDirectory: true)
    }

    private var cacheDirectory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory,
                                                 in: .userDomainMask)[0]
        return documents.appendingPathComponent("VoiceCache", isDirectory: true)
    }

    /// One-line pack summary for Settings (engine, version,
    /// sample rate); nil when no pack is imported.
    var packInfoLine: String? {
        guard let manifest else { return nil }
        let engineName = manifest.engine == "onnx" ? "ONNX" : "CoreML"
        let bertName = manifest.bertMode == "model" ? "带 BERT" : "零 BERT"
        return "音色包 v\(manifest.packVersion) · \(engineName) · \(bertName) · \(manifest.sampleRate) Hz"
    }

    func refresh() {
        let manifestURL = packDirectory.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode(VoicePackManifest.self, from: data),
              decoded.format == "mozhi-voice-pack" else {
            manifest = nil
            runner = nil
            isReady = false
            statusLine = "本地音色包还没导入。现在念的是 Fish 克隆音色或系统女声。"
            return
        }
        manifest = decoded
        phonemeEntries = Self.loadPhonemeTable(
            at: packDirectory.appendingPathComponent(decoded.phonemeTable))
        runner = Self.makeRunner(manifest: decoded, packDirectory: packDirectory)
        let missing = Self.missingFiles(manifest: decoded, packDirectory: packDirectory)
        if phonemeEntries.isEmpty {
            isReady = false
            statusLine = "音色包在，但音素表读不出来（\(decoded.phonemeTable)），本地音色用不了。"
        } else if !missing.isEmpty {
            isReady = false
            statusLine = "音色包不完整，缺：\(missing.joined(separator: "、"))。"
        } else if runner == nil {
            isReady = false
            statusLine = "音色包是 ONNX 引擎，这个版本还没接 ONNX 运行时，本地音色用不了（编译轮接上后即可）。"
        } else {
            isReady = true
            statusLine = "本地音色包已就绪，她的回话用她自己的声音念，离线也能用。"
        }
    }

    private static func missingFiles(manifest: VoicePackManifest,
                                     packDirectory: URL) -> [String] {
        let fm = FileManager.default
        var names = [manifest.models.t2s, manifest.models.vits, manifest.phonemeTable]
        if let bert = manifest.models.bert { names.append(bert) }
        return names.filter {
            !fm.fileExists(atPath: packDirectory.appendingPathComponent($0).path)
        }
    }

    private static func makeRunner(manifest: VoicePackManifest,
                                   packDirectory: URL) -> VoiceModelRunner? {
        switch manifest.engine {
        case "coreml":
            return CoreMLVoiceRunner(packDirectory: packDirectory)
        case "onnx":
            return OnnxVoiceRunner.make(packDirectory: packDirectory)
        default:
            return nil
        }
    }

    private static func loadPhonemeTable(at url: URL) -> [PhonemeEntry] {
        guard let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([PhonemeEntry].self, from: data) else {
            return []
        }
        // Longest match first: word entries beat single chars.
        return entries.sorted { $0.text.count > $1.text.count }
    }

    // MARK: - Import / delete

    /// Imports a voice-pack folder (manifest.json + model files
    /// + phonemes.json, as produced by round 51) into
    /// Documents/VoicePack, replacing any previous pack.
    /// Returns an error message on failure, nil on success.
    func importPack(from pickedURL: URL) -> String? {
        let scoped = pickedURL.startAccessingSecurityScopedResource()
        defer { if scoped { pickedURL.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: pickedURL.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return "选的不是音色包文件夹"
        }
        let manifestURL = pickedURL.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode(VoicePackManifest.self, from: data) else {
            return "这个文件夹里没有能读的 manifest.json，不是音色包"
        }
        guard decoded.format == "mozhi-voice-pack" else {
            return "manifest 的 format 不是 mozhi-voice-pack"
        }
        do {
            let staging = packDirectory.appendingPathExtension("staging")
            if fm.fileExists(atPath: staging.path) {
                try fm.removeItem(at: staging)
            }
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let contents = try fm.contentsOfDirectory(
                at: pickedURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            for item in contents {
                try fm.copyItem(at: item,
                                to: staging.appendingPathComponent(item.lastPathComponent))
            }
            let missing = Self.missingFiles(manifest: decoded, packDirectory: staging)
            guard missing.isEmpty else {
                try? fm.removeItem(at: staging)
                return "音色包不完整，缺：\(missing.joined(separator: "、"))"
            }
            if fm.fileExists(atPath: packDirectory.path) {
                try fm.removeItem(at: packDirectory)
            }
            try fm.moveItem(at: staging, to: packDirectory)
        } catch {
            return "音色包导入没成：\(error.localizedDescription)"
        }
        clearCache()
        refresh()
        return isReady ? nil : statusLine
    }

    func deletePack() {
        stop()
        try? FileManager.default.removeItem(at: packDirectory)
        clearCache()
        refresh()
    }

    private func clearCache() {
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    // MARK: - Playback

    /// Synthesizes and plays the text chunk by chunk. Returns
    /// false when nothing could be played, so the caller falls
    /// back to the next voice.
    func play(_ text: String) async -> Bool {
        guard isReady, let manifest, let runner else { return false }
        stop()
        playGeneration += 1
        let generation = playGeneration
        let chunks = Self.chunks(of: text, limit: manifest.maxCharsPerChunk)
        guard !chunks.isEmpty else { return false }

        isSynthesizing = true
        defer { isSynthesizing = false }
        var buffers: [AVAudioPCMBuffer] = []
        for chunk in chunks {
            if generation != playGeneration { return false }
            guard let samples = await synthesize(chunk, manifest: manifest,
                                                 runner: runner) else {
                return false
            }
            guard let buffer = Self.pcmBuffer(samples: samples,
                                              sampleRate: Double(manifest.sampleRate)) else {
                return false
            }
            buffers.append(buffer)
        }
        guard generation == playGeneration else { return false }
        lastError = nil
        return playBuffers(buffers, playbackRate: manifest.playbackRate,
                           generation: generation)
    }

    func stop() {
        playGeneration += 1
        if player.isPlaying { player.stop() }
        pendingBuffers = 0
        isPlaying = false
        isSynthesizing = false
    }

    private func playBuffers(_ buffers: [AVAudioPCMBuffer],
                             playbackRate: Double, generation: Int) -> Bool {
        guard prepareEngine(playbackRate: playbackRate) else { return false }
        let targetFormat = engine.mainMixerNode.outputFormat(forBus: 0)
        var converted: [AVAudioPCMBuffer] = []
        for buffer in buffers {
            guard let out = Self.convert(buffer, to: targetFormat) else { return false }
            converted.append(out)
        }
        guard !converted.isEmpty else { return false }
        pendingBuffers = converted.count
        isPlaying = true
        for buffer in converted {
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

    private func prepareEngine(playbackRate: Double) -> Bool {
        timePitch.rate = Float(playbackRate)
        if engineReady { return true }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
        } catch {
            lastError = "音频会话开不起来"
            return false
        }
        engine.attach(player)
        engine.attach(timePitch)
        let format = engine.mainMixerNode.outputFormat(forBus: 0)
        engine.connect(player, to: timePitch, format: format)
        engine.connect(timePitch, to: engine.mainMixerNode, format: format)
        engineReady = true
        return true
    }

    private static func pcmBuffer(samples: [Float], sampleRate: Double) -> AVAudioPCMBuffer? {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                         sampleRate: sampleRate,
                                         channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else {
            return nil
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for (index, sample) in samples.enumerated() {
            channel[index] = max(-1, min(1, sample))
        }
        return buffer
    }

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

    // MARK: - Synthesis pipeline

    /// One chunk: phonemize -> BERT features -> T2S semantic
    /// tokens -> SoVITS audio. Runs the (synchronous) model
    /// predictions off the main actor; results come back as
    /// plain float samples. Successful chunks are cached as wav
    /// (newest 20) so repeated lines replay instantly.
    private func synthesize(_ chunk: String, manifest: VoicePackManifest,
                            runner: VoiceModelRunner) async -> [Float]? {
        if let cached = cachedSamples(text: chunk, manifest: manifest) {
            return cached
        }
        let entries = phonemeEntries
        let packVersion = manifest.packVersion
        let samples: [Float]? = await Task.detached(priority: .userInitiated) {
            Self.synthesizeChunk(chunk, manifest: manifest,
                                 entries: entries, runner: runner)
        }.value
        guard let samples, !samples.isEmpty else {
            lastError = "本地合成没成（这一句念不出来）"
            return nil
        }
        saveToCache(samples, text: chunk, packVersion: packVersion,
                    sampleRate: manifest.sampleRate)
        return samples
    }

    private nonisolated static func synthesizeChunk(
        _ chunk: String, manifest: VoicePackManifest,
        entries: [PhonemeEntry], runner: VoiceModelRunner
    ) -> [Float]? {
        guard let phonemized = phonemize(chunk, entries: entries) else { return nil }
        let phonemeCount = phonemized.phonemeIDs.count
        guard phonemeCount > 0 else { return nil }

        // BERT features, phoneme-aligned [1,T,bertDim].
        let bertFeatures: [Float]
        if manifest.bertMode == "model", let bertModel = manifest.models.bert {
            guard let out = try? runner.run(modelFile: bertModel, inputs: [
                "token_ids": .ints(phonemized.tokenIDs,
                                   shape: [1, phonemized.tokenIDs.count]),
                "word2ph": .ints(phonemized.word2ph,
                                 shape: [1, phonemized.word2ph.count])
            ]), let features = out["bert_features"]?.floats,
               features.count == phonemeCount * manifest.bertDim else {
                return nil
            }
            bertFeatures = features
        } else {
            bertFeatures = [Float](repeating: 0,
                                   count: phonemeCount * manifest.bertDim)
        }

        // T2S: phonemes + BERT -> semantic tokens.
        guard let semantic = semanticTokens(manifest: manifest, runner: runner,
                                            phonemeIDs: phonemized.phonemeIDs,
                                            bertFeatures: bertFeatures),
              !semantic.isEmpty else {
            return nil
        }

        // SoVITS: semantic + phonemes + speed -> audio.
        guard let out = try? runner.run(modelFile: manifest.models.vits, inputs: [
            "semantic_ids": .ints(semantic, shape: [1, semantic.count]),
            "phoneme_ids": .ints(phonemized.phonemeIDs, shape: [1, phonemeCount]),
            "speed_factor": .floats([Float(manifest.speedFactor)], shape: [1])
        ]), let audio = out["audio"]?.floats, !audio.isEmpty else {
            return nil
        }
        return audio
    }

    private nonisolated static func semanticTokens(
        manifest: VoicePackManifest, runner: VoiceModelRunner,
        phonemeIDs: [Int32], bertFeatures: [Float]
    ) -> [Int32]? {
        let phonemeCount = phonemeIDs.count
        if manifest.t2sMode == "step" {
            return semanticTokensStepwise(manifest: manifest, runner: runner,
                                          phonemeIDs: phonemeIDs,
                                          bertFeatures: bertFeatures)
        }
        guard let out = try? runner.run(modelFile: manifest.models.t2s, inputs: [
            "phoneme_ids": .ints(phonemeIDs, shape: [1, phonemeCount]),
            "bert_features": .floats(bertFeatures,
                                     shape: [1, phonemeCount, manifest.bertDim])
        ]), var semantic = out["semantic_ids"]?.ints else {
            return nil
        }
        if let length = out["semantic_length"]?.ints?.first, length > 0,
           Int(length) < semantic.count {
            semantic = Array(semantic.prefix(Int(length)))
        }
        if let eosIndex = semantic.firstIndex(of: Int32(manifest.eosSemanticId)) {
            semantic = Array(semantic.prefix(eosIndex))
        }
        return semantic
    }

    /// Step-mode T2S: one token per predict, state tensors
    /// carried between steps under the manifest's state names.
    private nonisolated static func semanticTokensStepwise(
        manifest: VoicePackManifest, runner: VoiceModelRunner,
        phonemeIDs: [Int32], bertFeatures: [Float]
    ) -> [Int32]? {
        let stateInNames = manifest.stepStateNames ?? []
        let stateOutNames = manifest.stepStateOutNames ?? []
        guard stateInNames.count == stateOutNames.count else { return nil }
        var state: [String: VoiceTensor] = [:]
        var semantic: [Int32] = []
        var prevToken: Int32 = Int32(manifest.eosSemanticId)
        for step in 0..<manifest.maxSemanticSteps {
            var inputs: [String: VoiceTensor] = [
                "prev_token": .ints([prevToken], shape: [1, 1])
            ]
            if step == 0 {
                inputs["phoneme_ids"] = .ints(phonemeIDs, shape: [1, phonemeIDs.count])
                inputs["bert_features"] = .floats(
                    bertFeatures, shape: [1, phonemeIDs.count, manifest.bertDim])
            }
            for name in stateInNames {
                if let tensor = state[name] { inputs[name] = tensor }
            }
            guard let out = try? runner.run(modelFile: manifest.models.t2s,
                                            inputs: inputs),
                  let token = out["next_token"]?.ints?.first else {
                return nil
            }
            for (inName, outName) in zip(stateInNames, stateOutNames) {
                if let tensor = out[outName] { state[inName] = tensor }
            }
            // CoreML may surface bool outputs as int64 tensors.
            let doneFlag = out["done"]?.bool
                ?? ((out["done"]?.ints?.first ?? 0) != 0)
            if doneFlag { break }
            if token == Int32(manifest.eosSemanticId) { break }
            semantic.append(token)
            prevToken = token
        }
        return semantic
    }

    // MARK: - Phonemizer

    struct Phonemized {
        var phonemeIDs: [Int32]
        var tokenIDs: [Int32]
        var word2ph: [Int32]
    }

    /// Longest-match scan over the pack table. Entries carry
    /// both phoneme ids and BERT token ids, so phoneme_ids,
    /// token_ids and word2ph (phonemes per token) stay aligned
    /// by construction. Unknown characters are skipped; a chunk
    /// with no matched entry at all fails (returns nil).
    nonisolated static func phonemize(_ text: String,
                                      entries: [PhonemeEntry]) -> Phonemized? {
        var result = Phonemized(phonemeIDs: [], tokenIDs: [], word2ph: [])
        var rest = Substring(text)
        var matchedAny = false
        while !rest.isEmpty {
            if let entry = entries.first(where: { rest.hasPrefix($0.text) }) {
                matchedAny = true
                result.phonemeIDs.append(contentsOf: entry.phonemes.map(Int32.init))
                result.tokenIDs.append(contentsOf: entry.bertTokens.map(Int32.init))
                // Spread this entry's phonemes over its tokens:
                // first token takes the remainder so counts sum
                // to the entry's phoneme count.
                let tokenCount = max(entry.bertTokens.count, 1)
                let base = entry.phonemes.count / tokenCount
                var remainder = entry.phonemes.count - base * tokenCount
                for _ in 0..<tokenCount {
                    var count = base
                    if remainder > 0 { count += 1; remainder -= 1 }
                    result.word2ph.append(Int32(count))
                }
                rest = rest.dropFirst(entry.text.count)
            } else {
                rest = rest.dropFirst()
            }
        }
        return matchedAny ? result : nil
    }

    /// Splits spoken text into ≤limit-char chunks on sentence
    /// boundaries (GPT-SoVITS degrades on long inputs).
    static func chunks(of text: String, limit: Int) -> [String] {
        let limit = max(limit, 10)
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

    private func cacheKey(text: String, packVersion: Int) -> String {
        let digest = SHA256.hash(data: Data("v\(packVersion)\n\(text)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func cachedSamples(text: String, manifest: VoicePackManifest) -> [Float]? {
        let url = cacheDirectory.appendingPathComponent(
            cacheKey(text: text, packVersion: manifest.packVersion) + ".wav")
        guard let file = try? AVAudioFile(forReading: url),
              file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil,
              let channel = buffer.floatChannelData?[0] else {
            return nil
        }
        return Array(UnsafeBufferPointer(start: channel,
                                         count: Int(buffer.frameLength)))
    }

    private func saveToCache(_ samples: [Float], text: String,
                             packVersion: Int, sampleRate: Int) {
        try? FileManager.default.createDirectory(at: cacheDirectory,
                                                 withIntermediateDirectories: true)
        let url = cacheDirectory.appendingPathComponent(
            cacheKey(text: text, packVersion: packVersion) + ".wav")
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                         sampleRate: Double(sampleRate),
                                         channels: 1, interleaved: false),
              let buffer = Self.pcmBuffer(samples: samples,
                                          sampleRate: Double(sampleRate)),
              let file = try? AVAudioFile(forWriting: url, settings: format.settings) else {
            return
        }
        try? file.write(from: buffer)
        pruneCache()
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

// MARK: - Pack manifest & phoneme table (round-51 contract)

struct VoicePackManifest: Codable {
    struct Models: Codable {
        var t2s: String
        var vits: String
        var bert: String?
    }
    struct Reference: Codable {
        var audio: String
        var text: String
        var sha256: String
    }
    struct Source: Codable {
        var gptSovits: String
        var s1Sha256: String
        var s2Sha256: String
    }

    var format: String
    var packVersion: Int
    var engine: String
    var sampleRate: Int
    var playbackRate: Double
    var speedFactor: Double
    var maxCharsPerChunk: Int
    var bertMode: String
    var bertDim: Int
    var t2sMode: String
    var models: Models
    var phonemeTable: String
    var maxSemanticSteps: Int
    var eosSemanticId: Int
    var stepStateNames: [String]?
    var stepStateOutNames: [String]?
    var reference: Reference
    var source: Source
    var createdAt: String
}

struct PhonemeEntry: Codable {
    var text: String
    var phonemes: [Int]
    var bertTokens: [Int]
}

// MARK: - Model runners

/// Plain tensor exchange between the pipeline and an engine
/// runner. Ints travel as Int32 (CoreML multi-arrays accept
/// int32; the exported graphs declare their own dtypes and
/// the runner converts at the boundary).
enum VoiceTensor {
    case floats([Float], shape: [Int])
    case ints([Int32], shape: [Int])
    case bool(Bool)

    var floats: [Float]? {
        if case .floats(let values, _) = self { return values }
        return nil
    }
    var ints: [Int32]? {
        if case .ints(let values, _) = self { return values }
        return nil
    }
    var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }
}

protocol VoiceModelRunner: AnyObject {
    func run(modelFile: String, inputs: [String: VoiceTensor]) throws -> [String: VoiceTensor]
}

enum VoiceRunnerError: Error {
    case modelMissing(String)
    case predictionFailed(String)
    case runtimeUnavailable
}

/// CoreML runner: .mlpackage files are compiled once at first
/// use (MLModel.compileModel) into the pack's compiled/ cache;
/// .mlmodelc files load directly. CPU_AND_NE matches the
/// round-51 conversion settings.
final class CoreMLVoiceRunner: VoiceModelRunner {
    private let packDirectory: URL
    private var models: [String: MLModel] = [:]
    private let lock = NSLock()

    init(packDirectory: URL) {
        self.packDirectory = packDirectory
    }

    func run(modelFile: String, inputs: [String: VoiceTensor]) throws -> [String: VoiceTensor] {
        let model = try loadModel(file: modelFile)
        var features: [String: MLFeatureValue] = [:]
        for (name, tensor) in inputs {
            features[name] = try Self.featureValue(tensor)
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: features)
        let output = try model.prediction(from: provider)
        var result: [String: VoiceTensor] = [:]
        for name in output.featureNames {
            guard let value = output.featureValue(for: name) else { continue }
            result[name] = Self.tensor(from: value)
        }
        return result
    }

    private func loadModel(file: String) throws -> MLModel {
        lock.lock()
        defer { lock.unlock() }
        if let cached = models[file] { return cached }
        let url = packDirectory.appendingPathComponent(file)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw VoiceRunnerError.modelMissing(file)
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        let modelURL: URL
        if url.pathExtension.lowercased() == "mlpackage" {
            let compiledDir = packDirectory.appendingPathComponent("compiled",
                                                                   isDirectory: true)
            try? FileManager.default.createDirectory(at: compiledDir,
                                                     withIntermediateDirectories: true)
            let compiled = compiledDir.appendingPathComponent(
                url.deletingPathExtension().lastPathComponent + ".mlmodelc")
            if FileManager.default.fileExists(atPath: compiled.path) {
                modelURL = compiled
            } else {
                let temporary = try MLModel.compileModel(at: url)
                try FileManager.default.moveItem(at: temporary, to: compiled)
                modelURL = compiled
            }
        } else {
            modelURL = url
        }
        let model = try MLModel(contentsOf: modelURL, configuration: configuration)
        models[file] = model
        return model
    }

    private static func featureValue(_ tensor: VoiceTensor) throws -> MLFeatureValue {
        switch tensor {
        case .floats(let values, let shape):
            let array = try MLMultiArray(shape: shape.map(NSNumber.init),
                                         dataType: .float32)
            let pointer = array.dataPointer.assumingMemoryBound(to: Float.self)
            for (index, value) in values.enumerated() { pointer[index] = value }
            return MLFeatureValue(multiArray: array)
        case .ints(let values, let shape):
            let array = try MLMultiArray(shape: shape.map(NSNumber.init),
                                         dataType: .int32)
            let pointer = array.dataPointer.assumingMemoryBound(to: Int32.self)
            for (index, value) in values.enumerated() { pointer[index] = value }
            return MLFeatureValue(multiArray: array)
        case .bool(let value):
            return MLFeatureValue(int64: value ? 1 : 0)
        }
    }

    private static func tensor(from value: MLFeatureValue) -> VoiceTensor {
        switch value.type {
        case .multiArray:
            guard let array = value.multiArrayValue else { return .floats([], shape: []) }
            let shape = array.shape.map { $0.intValue }
            switch array.dataType {
            case .float32:
                let pointer = array.dataPointer.assumingMemoryBound(to: Float.self)
                return .floats(Array(UnsafeBufferPointer(start: pointer, count: array.count)),
                               shape: shape)
            case .float16:
                var values = [Float](repeating: 0, count: array.count)
                for index in 0..<array.count {
                    values[index] = array[index].floatValue
                }
                return .floats(values, shape: shape)
            case .int32:
                let pointer = array.dataPointer.assumingMemoryBound(to: Int32.self)
                return .ints(Array(UnsafeBufferPointer(start: pointer, count: array.count)),
                             shape: shape)
            default:
                var values = [Int32](repeating: 0, count: array.count)
                for index in 0..<array.count {
                    values[index] = array[index].int32Value
                }
                return .ints(values, shape: shape)
            }
        case .int64:
            return .ints([Int32(clamping: value.int64Value)], shape: [1])
        default:
            return .floats([], shape: [])
        }
    }
}

/// ONNX runner: used only when round 51 falls back to an ONNX
/// pack (engine "onnx"). The onnxruntime-ios binding is wired
/// at the compile round if that happens; until the module is
/// linked, make() returns nil and the pack honestly reports
/// unavailable instead of pretending to speak.
final class OnnxVoiceRunner: VoiceModelRunner {
    private let packDirectory: URL

    private init(packDirectory: URL) {
        self.packDirectory = packDirectory
    }

    static func make(packDirectory: URL) -> VoiceModelRunner? {
        #if canImport(OnnxRuntimeBindings)
        return OnnxVoiceRunner(packDirectory: packDirectory)
        #else
        return nil
        #endif
    }

    func run(modelFile: String, inputs: [String: VoiceTensor]) throws -> [String: VoiceTensor] {
        #if canImport(OnnxRuntimeBindings)
        return try runWithRuntime(modelFile: modelFile, inputs: inputs)
        #else
        throw VoiceRunnerError.runtimeUnavailable
        #endif
    }

    #if canImport(OnnxRuntimeBindings)
    private var sessions: [String: ORTSession] = [:]
    private lazy var environment: ORTEnv? = try? ORTEnv(loggingLevel: .warning)

    private func runWithRuntime(modelFile: String,
                                inputs: [String: VoiceTensor]) throws -> [String: VoiceTensor] {
        guard let environment else { throw VoiceRunnerError.runtimeUnavailable }
        let session: ORTSession
        if let cached = sessions[modelFile] {
            session = cached
        } else {
            let path = packDirectory.appendingPathComponent(modelFile).path
            guard FileManager.default.fileExists(atPath: path) else {
                throw VoiceRunnerError.modelMissing(modelFile)
            }
            let options = try ORTSessionOptions()
            session = try ORTSession(env: environment, modelPath: path,
                                     sessionOptions: options)
            sessions[modelFile] = session
        }
        var ortInputs: [String: ORTValue] = [:]
        for (name, tensor) in inputs {
            ortInputs[name] = try Self.ortValue(tensor)
        }
        let outputNames = Set(try session.outputNames())
        let outputs = try session.run(withInputs: ortInputs,
                                      outputNames: outputNames,
                                      runOptions: nil)
        var result: [String: VoiceTensor] = [:]
        for (name, value) in outputs {
            result[name] = try Self.tensor(from: value)
        }
        return result
    }

    private static func ortValue(_ tensor: VoiceTensor) throws -> ORTValue {
        switch tensor {
        case .floats(let values, let shape):
            let data = NSMutableData(bytes: values,
                                     length: values.count * MemoryLayout<Float>.size)
            return try ORTValue(tensorData: data, elementType: .float,
                                shape: shape.map(NSNumber.init))
        case .ints(let values, let shape):
            let widened = values.map(Int64.init)
            let data = NSMutableData(bytes: widened,
                                     length: widened.count * MemoryLayout<Int64>.size)
            return try ORTValue(tensorData: data, elementType: .int64,
                                shape: shape.map(NSNumber.init))
        case .bool(let value):
            var flag: UInt8 = value ? 1 : 0
            let data = NSMutableData(bytes: &flag, length: 1)
            return try ORTValue(tensorData: data, elementType: .bool,
                                shape: [1])
        }
    }

    private static func tensor(from value: ORTValue) throws -> VoiceTensor {
        let info = try value.tensorTypeAndShapeInfo()
        let shape = info.shape.map { $0.intValue }
        let data = try value.tensorData()
        switch info.elementType {
        case .float:
            let count = data.length / MemoryLayout<Float>.size
            var values = [Float](repeating: 0, count: count)
            data.getBytes(&values, length: data.length)
            return .floats(values, shape: shape)
        case .int64:
            let count = data.length / MemoryLayout<Int64>.size
            var raw = [Int64](repeating: 0, count: count)
            data.getBytes(&raw, length: data.length)
            return .ints(raw.map { Int32(clamping: $0) }, shape: shape)
        case .bool:
            var flag: UInt8 = 0
            data.getBytes(&flag, length: 1)
            return .bool(flag != 0)
        default:
            return .floats([], shape: shape)
        }
    }
    #endif
}
