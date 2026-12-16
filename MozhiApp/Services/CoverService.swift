import Foundation
import AVFoundation
import CoreML
import Accelerate

/// Cover conversion (翻唱): import a song, she re-sings it in
/// her voice on the phone. Pipeline: (optional Demucs stem
/// separation) -> RVC voice conversion (ContentVec features ->
/// RMVPE F0 -> HiFi-GAN generator, three CoreML models) -> mix
/// with the accompaniment -> m4a in Documents/Songs.
///
/// Every stage is protocol-based and fails honestly: a missing
/// model produces a plain "模型待导入" note, never a fake
/// result. Models are converted on the PC (coremltools, fp16;
/// see BUILD-REPORT) and imported by hand, same route as the
/// LLM/whisper files — the app never downloads models.

enum CoverError: Error {
    case modelMissing(String)
    case contractMismatch(String)
    case decodeFailed(String)
    case inferenceFailed(String)
    case cancelled

    var message: String {
        switch self {
        case .modelMissing(let detail): return detail
        case .contractMismatch(let detail): return "模型接口对不上：\(detail)"
        case .decodeFailed(let detail): return "音频解不开：\(detail)"
        case .inferenceFailed(let detail): return "转换失败：\(detail)"
        case .cancelled: return "已取消"
        }
    }
}

enum CoverStage: String, CaseIterable {
    case separating = "分轨"
    case features = "提取音色特征"
    case pitch = "提取音高"
    case synthesizing = "合成她的人声"
    case mixing = "混音"
    case exporting = "导出成品"
}

struct CoverParams: Equatable {
    /// Pitch shift in semitones (PC calibration picked +3).
    var pitchSemitones: Double = 3
    /// RVC index blend strength (PC calibration picked 0.70).
    var indexRate: Double = 0.70
    var vocalGainDB: Double = -3
    var accompanimentGainDB: Double = -12
}

enum CoverMode: String, CaseIterable {
    case full = "整曲"
    case stems = "分轨"
}

// MARK: - Audio helpers

enum CoverAudio {
    /// Decodes any AVFoundation-readable file to interleaved
    /// Float32 PCM at the requested rate/channel count (the
    /// reader resamples). Returns per-channel arrays.
    static func decode(url: URL, sampleRate: Double, channels: Int) async throws -> [[Float]] {
        let asset = AVURLAsset(url: url)
        let tracks: [AVAssetTrack]
        do {
            tracks = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            throw CoverError.decodeFailed("读不到音频轨（\(error.localizedDescription)）")
        }
        guard let track = tracks.first else {
            throw CoverError.decodeFailed("文件里没有音频轨")
        }
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw CoverError.decodeFailed(error.localizedDescription)
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw CoverError.decodeFailed("解码器不接受这个音频格式")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw CoverError.decodeFailed(reader.error?.localizedDescription ?? "解码启动失败")
        }
        var planar = [[Float]](repeating: [], count: channels)
        while reader.status == .reading {
            guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            let length = CMBlockBufferGetDataLength(blockBuffer)
            guard length > 0 else { continue }
            var bytes = [UInt8](repeating: 0, count: length)
            let status = CMBlockBufferCopyDataBytes(
                blockBuffer, atOffset: 0, dataLength: length, destination: &bytes)
            guard status == noErr else { continue }
            let frameCount = length / (MemoryLayout<Float>.size * channels)
            bytes.withUnsafeBufferPointer { raw in
                raw.baseAddress?.withMemoryRebound(
                    to: Float.self, capacity: frameCount * channels) { floats in
                    for frame in 0..<frameCount {
                        for channel in 0..<channels {
                            planar[channel].append(floats[frame * channels + channel])
                        }
                    }
                }
            }
        }
        if reader.status == .failed {
            throw CoverError.decodeFailed(reader.error?.localizedDescription ?? "解码中途失败")
        }
        guard let first = planar.first, !first.isEmpty else {
            throw CoverError.decodeFailed("解出的音频是空的")
        }
        // Mono source decoded as stereo request: duplicate channel.
        if channels == 2, planar[1].isEmpty {
            planar[1] = planar[0]
        }
        return planar
    }

    /// Writes interleaved 16-bit PCM WAV (mix/export intermediate).
    static func writeWAV(channels: [[Float]], sampleRate: Double, to url: URL) throws {
        let channelCount = channels.count
        let frameCount = channels.map(\.count).min() ?? 0
        guard frameCount > 0 else { throw CoverError.decodeFailed("没有可写的音频") }
        var data = Data()
        let bytesPerSample = 2
        let dataSize = frameCount * channelCount * bytesPerSample
        func append32(_ value: UInt32) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        func append16(_ value: UInt16) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append32(UInt32(36 + dataSize))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        append32(16)
        append16(1) // PCM
        append16(UInt16(channelCount))
        append32(UInt32(sampleRate))
        append32(UInt32(sampleRate) * UInt32(channelCount * bytesPerSample))
        append16(UInt16(channelCount * bytesPerSample))
        append16(16)
        data.append(contentsOf: Array("data".utf8))
        append32(UInt32(dataSize))
        for frame in 0..<frameCount {
            for channel in 0..<channelCount {
                let clamped = min(max(channels[channel][frame], -1), 1)
                append16(UInt16(bitPattern: Int16(clamped * 32767)))
            }
        }
        try data.write(to: url, options: .atomic)
    }

    /// Resamples mono PCM with AVAudioConverter (sinc-quality
    /// conversion, not linear interpolation).
    static func resampleMono(_ samples: [Float], from sourceRate: Double,
                             to targetRate: Double) throws -> [Float] {
        if sourceRate == targetRate { return samples }
        guard let sourceFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: sourceRate,
            channels: 1, interleaved: false),
            let targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: targetRate,
                channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: sourceFormat, to: targetFormat),
            let input = AVAudioPCMBuffer(
                pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(samples.count))
        else {
            throw CoverError.decodeFailed("采样率转换建不起来")
        }
        input.frameLength = AVAudioFrameCount(samples.count)
        if let channel = input.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        }
        let capacity = AVAudioFrameCount(Double(samples.count) * targetRate / sourceRate) + 4096
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
            throw CoverError.decodeFailed("采样率转换建不起来")
        }
        var fed = false
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
            if fed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            fed = true
            inputStatus.pointee = .haveData
            return input
        }
        guard status != .error, let channel = output.floatChannelData?[0] else {
            throw CoverError.decodeFailed("采样率转换失败：\(conversionError?.localizedDescription ?? "未知")")
        }
        return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }

    /// Exports a WAV to m4a (AppleM4A preset).
    static func exportM4A(from wavURL: URL, to outputURL: URL) async throws {
        let asset = AVURLAsset(url: wavURL)
        guard let session = AVAssetExportSession(
            asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw CoverError.inferenceFailed("系统导出器不可用")
        }
        session.outputURL = outputURL
        session.outputFileType = .m4a
        await session.export()
        guard session.status == .completed else {
            throw CoverError.inferenceFailed(session.error?.localizedDescription ?? "导出失败")
        }
    }
}

// MARK: - CoreML helpers

enum CoreMLHelper {
    static func loadModel(at url: URL) throws -> MLModel {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        do {
            return try MLModel(contentsOf: url, configuration: configuration)
        } catch {
            throw CoverError.inferenceFailed("模型加载失败（\(url.lastPathComponent)）：\(error.localizedDescription)")
        }
    }

    /// Verifies the model exposes the expected input/output
    /// names; on mismatch the error lists what it actually has.
    static func checkContract(_ model: MLModel, inputs: [String], outputs: [String],
                              modelName: String) throws {
        let description = model.modelDescription
        let actualInputs = Set(description.inputDescriptionsByName.keys)
        let actualOutputs = Set(description.outputDescriptionsByName.keys)
        let missingInputs = inputs.filter { !actualInputs.contains($0) }
        let missingOutputs = outputs.filter { !actualOutputs.contains($0) }
        guard missingInputs.isEmpty, missingOutputs.isEmpty else {
            throw CoverError.contractMismatch(
                "\(modelName) 缺输入 \(missingInputs) / 缺输出 \(missingOutputs)；实际输入 \(actualInputs.sorted())、输出 \(actualOutputs.sorted())。按 BUILD-REPORT 的接口名重新转换模型。")
        }
    }

    static func multiArray(shape: [Int], fill: (UnsafeMutablePointer<Float>, Int) -> Void) throws -> MLMultiArray {
        let nsShape = shape.map { NSNumber(value: $0) }
        let array: MLMultiArray
        do {
            array = try MLMultiArray(shape: nsShape, dataType: .float32)
        } catch {
            throw CoverError.inferenceFailed("张量建不起来：\(error.localizedDescription)")
        }
        let count = shape.reduce(1, *)
        array.dataPointer.withMemoryRebound(to: Float.self, capacity: count) { pointer in
            fill(pointer, count)
        }
        return array
    }

    /// Reads a Float32 MLMultiArray into a flat [Float], honoring
    /// strides (falls back to element access when non-contiguous).
    static func floats(from array: MLMultiArray) -> [Float] {
        let count = array.count
        let shape = array.shape.map { $0.intValue }
        let strides = array.strides.map { $0.intValue }
        var expectedStrides: [Int] = []
        var running = 1
        for dimension in shape.reversed() {
            expectedStrides.insert(running, at: 0)
            running *= dimension
        }
        if strides == expectedStrides, array.dataType == .float32 {
            return array.dataPointer.withMemoryRebound(to: Float.self, capacity: count) { pointer in
                Array(UnsafeBufferPointer(start: pointer, count: count))
            }
        }
        var result: [Float] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            result.append(array[index].floatValue)
        }
        return result
    }

    static func predict(_ model: MLModel, inputs: [String: MLFeatureValue]) throws -> MLFeatureProvider {
        let provider: MLFeatureProvider
        do {
            provider = try MLDictionaryFeatureProvider(dictionary: inputs)
        } catch {
            throw CoverError.inferenceFailed("输入组装失败：\(error.localizedDescription)")
        }
        do {
            return try model.prediction(from: provider)
        } catch {
            throw CoverError.inferenceFailed("推理失败：\(error.localizedDescription)")
        }
    }

    static func outputArray(_ provider: MLFeatureProvider, name: String) throws -> MLMultiArray {
        guard let value = provider.featureValue(for: name), let array = value.multiArrayValue else {
            throw CoverError.contractMismatch("输出 \(name) 不是张量")
        }
        return array
    }
}

// MARK: - Separation (Demucs)

/// Stem separation boundary: stereo 44.1 kHz in, vocals +
/// accompaniment out. Progress reports 0...1.
protocol SeparationEngine: AnyObject {
    func separate(stereo: [[Float]], progress: @escaping (Double) -> Void) async throws
        -> (vocals: [[Float]], accompaniment: [[Float]])
}

final class PlaceholderSeparationEngine: SeparationEngine {
    func separate(stereo: [[Float]], progress: @escaping (Double) -> Void) async throws
        -> (vocals: [[Float]], accompaniment: [[Float]]) {
        throw CoverError.modelMissing(
            "分轨模型待导入：整曲模式需要 HTDemucs 模型（设置里导入 demucs*.mlmodelc）。也可以先用分轨模式，分别导入人声轨和伴奏轨。")
    }
}

/// HTDemucs CoreML engine. Contract (see BUILD-REPORT):
/// input "audio" [1, 2, 343980] Float32 (7.8 s @ 44.1 kHz),
/// outputs "vocals" and "accompaniment", same shape. Chunks
/// run at 50% overlap with triangular crossfade overlap-add.
final class CoreMLDemucsEngine: SeparationEngine {
    static let chunkSamples = 343_980 // 7.8 s * 44100

    private let modelURL: URL
    private var model: MLModel?

    init(modelURL: URL) {
        self.modelURL = modelURL
    }

    func separate(stereo: [[Float]], progress: @escaping (Double) -> Void) async throws
        -> (vocals: [[Float]], accompaniment: [[Float]]) {
        let model = try loadedModel()
        let total = stereo.first?.count ?? 0
        guard total > 0 else { throw CoverError.decodeFailed("整曲音频是空的") }
        let chunk = Self.chunkSamples
        let hop = chunk / 2
        var vocals = [[Float]](repeating: [Float](repeating: 0, count: total), count: 2)
        var accompaniment = [[Float]](repeating: [Float](repeating: 0, count: total), count: 2)
        var weights = [Float](repeating: 0, count: total)

        var starts: [Int] = []
        var start = 0
        while start < total {
            starts.append(start)
            if start + chunk >= total { break }
            start += hop
        }
        for (index, chunkStart) in starts.enumerated() {
            try Task.checkCancellation()
            let input = try CoreMLHelper.multiArray(shape: [1, 2, chunk]) { pointer, _ in
                for channel in 0..<2 {
                    for offset in 0..<chunk {
                        let position = chunkStart + offset
                        pointer[channel * chunk + offset] =
                            position < total ? stereo[channel][position] : 0
                    }
                }
            }
            let result = try CoreMLHelper.predict(model, inputs: [
                "audio": MLFeatureValue(multiArray: input)
            ])
            let chunkVocals = CoreMLHelper.floats(
                from: try CoreMLHelper.outputArray(result, name: "vocals"))
            let chunkAccompaniment = CoreMLHelper.floats(
                from: try CoreMLHelper.outputArray(result, name: "accompaniment"))
            guard chunkVocals.count >= chunk * 2, chunkAccompaniment.count >= chunk * 2 else {
                throw CoverError.contractMismatch(
                    "分轨输出长度不对（人声 \(chunkVocals.count)、伴奏 \(chunkAccompaniment.count)，期望 \(chunk * 2)）")
            }
            for offset in 0..<chunk {
                let position = chunkStart + offset
                guard position < total else { break }
                // Triangular window: full weight mid-chunk,
                // ramping at the edges for clean crossfades.
                let edge = min(offset, chunk - 1 - offset)
                let weight = min(Float(edge) / Float(hop), 1)
                weights[position] += weight
                for channel in 0..<2 {
                    vocals[channel][position] += chunkVocals[channel * chunk + offset] * weight
                    accompaniment[channel][position] +=
                        chunkAccompaniment[channel * chunk + offset] * weight
                }
            }
            progress(Double(index + 1) / Double(starts.count))
        }
        for position in 0..<total where weights[position] > 0 {
            for channel in 0..<2 {
                vocals[channel][position] /= weights[position]
                accompaniment[channel][position] /= weights[position]
            }
        }
        return (vocals, accompaniment)
    }

    private func loadedModel() throws -> MLModel {
        if let model { return model }
        let loaded = try CoreMLHelper.loadModel(at: modelURL)
        try CoreMLHelper.checkContract(
            loaded, inputs: ["audio"], outputs: ["vocals", "accompaniment"],
            modelName: modelURL.lastPathComponent)
        model = loaded
        return loaded
    }
}

// MARK: - RVC voice conversion

/// RVC boundary: mono vocal file in, her-voice 40 kHz mono
/// samples out. Stages report through `progress` as
/// (stage, fractionWithinStage).
protocol RVCPhoneEngine: AnyObject {
    func convert(vocalURL: URL, params: CoverParams,
                 progress: @escaping (CoverStage, Double) -> Void) async throws -> [Float]
}

final class PlaceholderRVCEngine: RVCPhoneEngine {
    func convert(vocalURL: URL, params: CoverParams,
                 progress: @escaping (CoverStage, Double) -> Void) async throws -> [Float] {
        throw CoverError.modelMissing(
            "RVC 模型待导入：变声需要三件套（contentvec / rmvpe / generator，设置里导入 RVC 模型包）。模型在电脑上转好 CoreML 后传手机导入。")
    }
}

/// RVC v2 chain in three CoreML models (contracts in
/// BUILD-REPORT):
/// - contentvec: "audio" [1, T] 16 kHz -> "features" [1, F, 768] (50 fps)
/// - rmvpe: "audio" [1, T] 16 kHz -> "f0" [1, F2] Hz (100 fps)
/// - generator: "features" [1, F, 768] + "f0" [1, F] -> "audio" [1, F*800] 40 kHz
/// Index retrieval: optional rvc-index.bin (Float32 [N, 768]);
/// per-frame top-8 cosine neighbors via vDSP, softmax-weighted
/// blend at `indexRate`. Unvoiced frames keep raw features
/// (protect). Windows of 15 s with 100 ms join crossfades.
final class CoreMLRVCEngine: RVCPhoneEngine {
    static let featureDimension = 768
    static let featureFPS = 50
    static let samplesPerFrame = 800 // 40000 / 50
    static let windowSeconds = 15
    static let maxIndexVectors = 30_000

    struct ModelURLs {
        let contentVec: URL
        let rmvpe: URL
        let generator: URL
        let index: URL?
    }

    private let urls: ModelURLs
    private var contentVecModel: MLModel?
    private var rmvpeModel: MLModel?
    private var generatorModel: MLModel?
    private var indexVectors: [Float]?
    private var indexCount = 0
    private(set) var indexNote = ""

    init(urls: ModelURLs) {
        self.urls = urls
    }

    func convert(vocalURL: URL, params: CoverParams,
                 progress: @escaping (CoverStage, Double) -> Void) async throws -> [Float] {
        let contentVec = try loadContentVec()
        let rmvpe = try loadRMVPE()
        let generator = try loadGenerator()
        loadIndexIfNeeded()

        let decoded = try await CoverAudio.decode(url: vocalURL, sampleRate: 16000, channels: 1)
        let audio16k = decoded[0]
        let windowSamples = Self.windowSeconds * 16000
        let windowCount = max(1, (audio16k.count + windowSamples - 1) / windowSamples)
        let pitchFactor = Float(pow(2.0, params.pitchSemitones / 12.0))

        var output: [Float] = []
        let crossfade = 4000 // 100 ms @ 40 kHz
        for windowIndex in 0..<windowCount {
            try Task.checkCancellation()
            let start = windowIndex * windowSamples
            let end = min(start + windowSamples, audio16k.count)
            let window = Array(audio16k[start..<end])
            let stageFraction = Double(windowIndex) / Double(windowCount)
            let stageSpan = 1.0 / Double(windowCount)

            progress(.features, stageFraction)
            let features = try extractFeatures(window, model: contentVec)
            let frameCount = features.count / Self.featureDimension
            guard frameCount > 0 else {
                throw CoverError.inferenceFailed("音色特征是空的（第 \(windowIndex + 1) 段）")
            }
            progress(.pitch, stageFraction)
            var f0 = try extractF0(window, model: rmvpe, frameCount: frameCount)
            for index in f0.indices where f0[index] > 0 {
                f0[index] *= pitchFactor
            }
            let blended = blendIndex(features: features, f0: f0, rate: Float(params.indexRate))
            progress(.synthesizing, stageFraction)
            let synthesized = try synthesize(
                features: blended, f0: f0, frameCount: frameCount, model: generator)
            progress(.synthesizing, stageFraction + stageSpan)

            if output.isEmpty {
                output = synthesized
            } else {
                let overlap = min(crossfade, output.count, synthesized.count)
                for offset in 0..<overlap {
                    let weight = Float(offset) / Float(overlap)
                    output[output.count - overlap + offset] =
                        output[output.count - overlap + offset] * (1 - weight)
                        + synthesized[offset] * weight
                }
                output.append(contentsOf: synthesized.dropFirst(overlap))
            }
        }
        guard !output.isEmpty else {
            throw CoverError.inferenceFailed("合成结果是空的")
        }
        return output
    }

    // MARK: Stages

    private func extractFeatures(_ window: [Float], model: MLModel) throws -> [Float] {
        let input = try CoreMLHelper.multiArray(shape: [1, window.count]) { pointer, _ in
            window.withUnsafeBufferPointer { pointer.update(from: $0.baseAddress!, count: window.count) }
        }
        let result = try CoreMLHelper.predict(model, inputs: [
            "audio": MLFeatureValue(multiArray: input)
        ])
        let array = try CoreMLHelper.outputArray(result, name: "features")
        let features = CoreMLHelper.floats(from: array)
        guard features.count % Self.featureDimension == 0 else {
            throw CoverError.contractMismatch(
                "features 长度 \(features.count) 不是 \(Self.featureDimension) 的倍数")
        }
        return features
    }

    /// RMVPE runs at 100 fps; feature frames at 50 fps. Aligns
    /// by averaging each F0 pair (voiced frames only).
    private func extractF0(_ window: [Float], model: MLModel, frameCount: Int) throws -> [Float] {
        let input = try CoreMLHelper.multiArray(shape: [1, window.count]) { pointer, _ in
            window.withUnsafeBufferPointer { pointer.update(from: $0.baseAddress!, count: window.count) }
        }
        let result = try CoreMLHelper.predict(model, inputs: [
            "audio": MLFeatureValue(multiArray: input)
        ])
        let raw = CoreMLHelper.floats(from: try CoreMLHelper.outputArray(result, name: "f0"))
        guard !raw.isEmpty else {
            throw CoverError.inferenceFailed("音高提取结果是空的")
        }
        var aligned = [Float](repeating: 0, count: frameCount)
        for frame in 0..<frameCount {
            let pairStart = frame * 2
            if pairStart + 1 < raw.count {
                let a = raw[pairStart], b = raw[pairStart + 1]
                aligned[frame] = (a > 0 && b > 0) ? (a + b) / 2 : max(a, b)
            } else if pairStart < raw.count {
                aligned[frame] = raw[pairStart]
            }
        }
        return aligned
    }

    private func synthesize(features: [Float], f0: [Float],
                            frameCount: Int, model: MLModel) throws -> [Float] {
        let featureInput = try CoreMLHelper.multiArray(
            shape: [1, frameCount, Self.featureDimension]) { pointer, _ in
            features.withUnsafeBufferPointer {
                pointer.update(from: $0.baseAddress!, count: features.count)
            }
        }
        let f0Input = try CoreMLHelper.multiArray(shape: [1, frameCount]) { pointer, _ in
            f0.withUnsafeBufferPointer { pointer.update(from: $0.baseAddress!, count: f0.count) }
        }
        let result = try CoreMLHelper.predict(model, inputs: [
            "features": MLFeatureValue(multiArray: featureInput),
            "f0": MLFeatureValue(multiArray: f0Input)
        ])
        var audio = CoreMLHelper.floats(from: try CoreMLHelper.outputArray(result, name: "audio"))
        let expected = frameCount * Self.samplesPerFrame
        if audio.count > expected {
            audio = Array(audio.prefix(expected))
        } else if audio.count < expected {
            audio.append(contentsOf: [Float](repeating: 0, count: expected - audio.count))
        }
        return audio
    }

    // MARK: Index blend

    private func loadIndexIfNeeded() {
        guard indexVectors == nil, let indexURL = urls.index else { return }
        guard let data = try? Data(contentsOf: indexURL) else {
            indexNote = "index 文件读不到，按无 index 处理"
            indexVectors = []
            return
        }
        let dimension = Self.featureDimension
        let totalVectors = data.count / (MemoryLayout<Float>.size * dimension)
        guard totalVectors > 0 else {
            indexNote = "index 文件是空的，按无 index 处理"
            indexVectors = []
            return
        }
        var vectors = [Float](repeating: 0, count: totalVectors * dimension)
        data.withUnsafeBytes { raw in
            vectors.withUnsafeMutableBufferPointer { destination in
                destination.baseAddress?.update(
                    from: raw.baseAddress!.assumingMemoryBound(to: Float.self),
                    count: totalVectors * dimension)
            }
        }
        // Cap the bank: stride-sample beyond the cap so the
        // per-window matrix multiply stays bounded.
        if totalVectors > Self.maxIndexVectors {
            let stride = Double(totalVectors) / Double(Self.maxIndexVectors)
            var sampled: [Float] = []
            sampled.reserveCapacity(Self.maxIndexVectors * dimension)
            for kept in 0..<Self.maxIndexVectors {
                let source = Int(Double(kept) * stride)
                sampled.append(contentsOf: vectors[(source * dimension)..<((source + 1) * dimension)])
            }
            vectors = sampled
            indexCount = Self.maxIndexVectors
            indexNote = "index 共 \(totalVectors) 条，抽样 \(Self.maxIndexVectors) 条使用"
        } else {
            indexCount = totalVectors
        }
        // L2-normalize rows for cosine similarity via dot product.
        for row in 0..<indexCount {
            let offset = row * dimension
            var norm: Float = 0
            vDSP_svesq(Array(vectors[offset..<(offset + dimension)]), 1, &norm, vDSP_Length(dimension))
            norm = sqrt(norm)
            if norm > 0 {
                var scale = 1 / norm
                vDSP_vsmul(Array(vectors[offset..<(offset + dimension)]), 1, &scale,
                           &vectors[offset], 1, vDSP_Length(dimension))
            }
        }
        // Store transposed [768, N] so vDSP_mmul computes
        // features x bank^T directly; neighbor averaging reads
        // bankT[dimensionIndex * indexCount + vectorIndex].
        var transposed = [Float](repeating: 0, count: dimension * indexCount)
        for row in 0..<indexCount {
            for dimensionIndex in 0..<dimension {
                transposed[dimensionIndex * indexCount + row] = vectors[row * dimension + dimensionIndex]
            }
        }
        indexVectors = transposed
    }

    /// Blends each voiced frame's feature toward its top-8
    /// index neighbors. Unvoiced frames (f0 == 0) keep the raw
    /// feature, mirroring RVC's protect behavior. `indexVectors`
    /// is stored transposed [768, N].
    private func blendIndex(features: [Float], f0: [Float], rate: Float) -> [Float] {
        guard rate > 0, let bankT = indexVectors, indexCount > 0 else { return features }
        let dimension = Self.featureDimension
        let frameCount = features.count / dimension
        // Normalize feature rows (copy) for cosine scoring.
        var normalized = features
        for frame in 0..<frameCount {
            let offset = frame * dimension
            var norm: Float = 0
            vDSP_svesq(Array(normalized[offset..<(offset + dimension)]), 1, &norm, vDSP_Length(dimension))
            norm = sqrt(norm)
            if norm > 0 {
                var scale = 1 / norm
                vDSP_vsmul(Array(normalized[offset..<(offset + dimension)]), 1, &scale,
                           &normalized[offset], 1, vDSP_Length(dimension))
            }
        }
        // scores = normalized [F,768] x bankT [768,N] -> [F,N]
        var scores = [Float](repeating: 0, count: frameCount * indexCount)
        vDSP_mmul(normalized, 1, bankT, 1, &scores, 1,
                  vDSP_Length(frameCount), vDSP_Length(indexCount), vDSP_Length(dimension))
        var blended = features
        let topK = 8
        for frame in 0..<frameCount where f0[frame] > 0 {
            let row = Array(scores[(frame * indexCount)..<((frame + 1) * indexCount)])
            var best: [(index: Int, score: Float)] = []
            for (candidate, score) in row.enumerated() {
                if best.count < topK {
                    best.append((candidate, score))
                    best.sort { $0.score > $1.score }
                } else if score > best[topK - 1].score {
                    best[topK - 1] = (candidate, score)
                    best.sort { $0.score > $1.score }
                }
            }
            // Softmax weights over cosine scores (temperature 10).
            let maxScore = best.first?.score ?? 0
            var weights = best.map { exp(($0.score - maxScore) * 10) }
            let weightSum = weights.reduce(0, +)
            guard weightSum > 0 else { continue }
            weights = weights.map { $0 / weightSum }
            let featureOffset = frame * dimension
            for dimensionIndex in 0..<dimension {
                var neighborAverage: Float = 0
                for (slot, entry) in best.enumerated() {
                    neighborAverage += weights[slot] * bankT[dimensionIndex * indexCount + entry.index]
                }
                blended[featureOffset + dimensionIndex] =
                    features[featureOffset + dimensionIndex] * (1 - rate) + neighborAverage * rate
            }
        }
        return blended
    }

    // MARK: Model loading

    private func loadContentVec() throws -> MLModel {
        if let contentVecModel { return contentVecModel }
        let loaded = try CoreMLHelper.loadModel(at: urls.contentVec)
        try CoreMLHelper.checkContract(
            loaded, inputs: ["audio"], outputs: ["features"], modelName: "contentvec")
        contentVecModel = loaded
        return loaded
    }

    private func loadRMVPE() throws -> MLModel {
        if let rmvpeModel { return rmvpeModel }
        let loaded = try CoreMLHelper.loadModel(at: urls.rmvpe)
        try CoreMLHelper.checkContract(
            loaded, inputs: ["audio"], outputs: ["f0"], modelName: "rmvpe")
        rmvpeModel = loaded
        return loaded
    }

    private func loadGenerator() throws -> MLModel {
        if let generatorModel { return generatorModel }
        let loaded = try CoreMLHelper.loadModel(at: urls.generator)
        try CoreMLHelper.checkContract(
            loaded, inputs: ["features", "f0"], outputs: ["audio"], modelName: "generator")
        generatorModel = loaded
        return loaded
    }
}

// MARK: - Model store

/// Owns the cover model files: Demucs in Documents/Models
/// (demucs*.mlmodelc), the RVC trio + optional index in
/// Documents/Models/rvc/. Imported by hand from the PC
/// conversion output; the app never downloads models.
@MainActor
final class CoverModelStore: ObservableObject {
    static let shared = CoverModelStore()

    @Published private(set) var demucsModelName: String?
    @Published private(set) var rvcStatusLine = "RVC 模型还没导入"
    @Published private(set) var demucsStatusLine = "分轨模型还没导入"

    private init() { refresh() }

    var modelsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Models", isDirectory: true)
    }

    var rvcDirectory: URL {
        modelsDirectory.appendingPathComponent("rvc", isDirectory: true)
    }

    var demucsModelURL: URL? {
        guard let demucsModelName else { return nil }
        return modelsDirectory.appendingPathComponent(demucsModelName)
    }

    var rvcModelURLs: CoreMLRVCEngine.ModelURLs? {
        let contentVec = rvcDirectory.appendingPathComponent("contentvec.mlmodelc")
        let rmvpe = rvcDirectory.appendingPathComponent("rmvpe.mlmodelc")
        let generator = rvcDirectory.appendingPathComponent("generator.mlmodelc")
        let fm = FileManager.default
        guard fm.fileExists(atPath: contentVec.path),
              fm.fileExists(atPath: rmvpe.path),
              fm.fileExists(atPath: generator.path) else { return nil }
        let index = rvcDirectory.appendingPathComponent("rvc-index.bin")
        return CoreMLRVCEngine.ModelURLs(
            contentVec: contentVec, rmvpe: rmvpe, generator: generator,
            index: fm.fileExists(atPath: index.path) ? index : nil)
    }

    var hasRVC: Bool { rvcModelURLs != nil }
    var hasDemucs: Bool { demucsModelURL != nil }

    func refresh() {
        let fm = FileManager.default
        try? fm.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: rvcDirectory, withIntermediateDirectories: true)
        let contents = (try? fm.contentsOfDirectory(
            at: modelsDirectory, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles])) ?? []
        demucsModelName = contents
            .first { $0.pathExtension.lowercased() == "mlmodelc"
                && $0.lastPathComponent.lowercased().contains("demucs") }?
            .lastPathComponent
        demucsStatusLine = demucsModelName.map { "分轨模型 \($0) 已就绪（整曲模式可用）" }
            ?? "分轨模型还没导入。整曲模式需要它；分轨模式不用。"
        if let urls = rvcModelURLs {
            rvcStatusLine = urls.index != nil
                ? "RVC 三件套已就绪（含 index）"
                : "RVC 三件套已就绪（无 index 文件，index 强度按 0 处理）"
        } else {
            let fm2 = FileManager.default
            let pieces = ["contentvec", "rmvpe", "generator"].map { name in
                fm2.fileExists(atPath: rvcDirectory.appendingPathComponent("\(name).mlmodelc").path)
                    ? "\(name)✓" : "\(name)✗"
            }
            rvcStatusLine = "RVC 模型还没齐（\(pieces.joined(separator: " / "))）。电脑转好 CoreML 后导入模型包。"
        }
    }

    /// Imports a demucs*.mlmodelc bundle (directory) into
    /// Documents/Models. Returns an error message on failure.
    func importDemucsModel(from pickedURL: URL) -> String? {
        let scoped = pickedURL.startAccessingSecurityScopedResource()
        defer { if scoped { pickedURL.stopAccessingSecurityScopedResource() } }
        guard pickedURL.pathExtension.lowercased() == "mlmodelc",
              pickedURL.lastPathComponent.lowercased().contains("demucs") else {
            return "这不是分轨模型（要 demucs 开头的 .mlmodelc）"
        }
        return copyIntoModels(pickedURL)
    }

    /// Imports the RVC package: a folder containing
    /// contentvec.mlmodelc / rmvpe.mlmodelc / generator.mlmodelc
    /// (+ optional rvc-index.bin), or a single one of those
    /// files. Validates completeness after copying.
    func importRVCPackage(from pickedURL: URL) -> String? {
        let scoped = pickedURL.startAccessingSecurityScopedResource()
        defer { if scoped { pickedURL.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: pickedURL.path, isDirectory: &isDirectory) else {
            return "选的文件找不到了"
        }
        do {
            if isDirectory.boolValue {
                let contents = try fm.contentsOfDirectory(
                    at: pickedURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                var copied = 0
                for item in contents where Self.isRVCFile(item.lastPathComponent) {
                    try copyReplacing(item, to: rvcDirectory.appendingPathComponent(item.lastPathComponent))
                    copied += 1
                }
                guard copied > 0 else {
                    return "这个文件夹里没有 RVC 模型文件（要 contentvec / rmvpe / generator 的 .mlmodelc）"
                }
            } else {
                guard Self.isRVCFile(pickedURL.lastPathComponent) else {
                    return "这不是 RVC 模型文件（要 contentvec / rmvpe / generator 的 .mlmodelc 或 rvc-index.bin）"
                }
                try copyReplacing(pickedURL,
                                  to: rvcDirectory.appendingPathComponent(pickedURL.lastPathComponent))
            }
        } catch {
            return "RVC 模型导入没成：\(error.localizedDescription)"
        }
        refresh()
        return hasRVC ? nil : "已导入一部分，\(rvcStatusLine)"
    }

    private static func isRVCFile(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return lowered == "rvc-index.bin"
            || (lowered.hasSuffix(".mlmodelc")
                && (lowered.contains("contentvec") || lowered.contains("rmvpe")
                    || lowered.contains("generator")))
    }

    private func copyIntoModels(_ pickedURL: URL) -> String? {
        do {
            try copyReplacing(pickedURL,
                              to: modelsDirectory.appendingPathComponent(pickedURL.lastPathComponent))
        } catch {
            return "模型导入没成：\(error.localizedDescription)"
        }
        refresh()
        return nil
    }

    private func copyReplacing(_ source: URL, to destination: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.copyItem(at: source, to: destination)
    }
}

// MARK: - Cover service (orchestration)

/// The cover pipeline iuL drives from CoverView (and chat via
/// ```cover:```). Imports land in Documents/Songs/source/;
/// finished covers land in Documents/Songs/ and join the song
/// library. Progress is staged; cancellation cleans temp files.
@MainActor
final class CoverService: ObservableObject {
    static let shared = CoverService()

    @Published private(set) var isConverting = false
    @Published private(set) var stage: CoverStage?
    @Published private(set) var stageProgress: Double = 0
    @Published private(set) var statusLine = "选一首歌，她换成自己的声音唱给你听。"
    @Published private(set) var lastResult: Song?
    /// Set when she triggers a cover in chat; ChatView presents
    /// CoverView and clears it.
    @Published var coverRequestTitle: String?

    private var conversionTask: Task<Void, Never>?
    private let modelStore = CoverModelStore.shared
    private let songLibrary = SongLibrary.shared

    private init() {}

    var sourceDirectory: URL {
        songLibrary.songsDirectory.appendingPathComponent("source", isDirectory: true)
    }

    var overallProgress: Double {
        guard let stage else { return 0 }
        let stages = CoverStage.allCases
        guard let index = stages.firstIndex(of: stage) else { return 0 }
        return (Double(index) + stageProgress) / Double(stages.count)
    }

    /// Copies a picked audio file into Songs/source (the
    /// conversion reads from there; originals stay untouched).
    func importSource(from pickedURL: URL) -> URL? {
        let scoped = pickedURL.startAccessingSecurityScopedResource()
        defer { if scoped { pickedURL.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        try? fm.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        let destination = sourceDirectory.appendingPathComponent(pickedURL.lastPathComponent)
        do {
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.copyItem(at: pickedURL, to: destination)
            return destination
        } catch {
            statusLine = "歌曲导入没成：\(error.localizedDescription)"
            return nil
        }
    }

    func startConversion(mode: CoverMode, fullURL: URL?, vocalURL: URL?,
                         accompanimentURL: URL?, params: CoverParams) {
        guard !isConverting else { return }
        conversionTask = Task {
            await convert(mode: mode, fullURL: fullURL, vocalURL: vocalURL,
                          accompanimentURL: accompanimentURL, params: params)
        }
    }

    func cancelConversion() {
        conversionTask?.cancel()
    }

    private func convert(mode: CoverMode, fullURL: URL?, vocalURL: URL?,
                         accompanimentURL: URL?, params: CoverParams) async {
        isConverting = true
        lastResult = nil
        defer {
            isConverting = false
            stage = nil
            stageProgress = 0
        }
        // Model URLs are read on the main actor; the heavy
        // pipeline itself runs nonisolated so the UI (and the
        // progress bar) stays alive during inference.
        let demucsURL = modelStore.demucsModelURL
        let rvcURLs = modelStore.rvcModelURLs
        let songsDirectory = songLibrary.songsDirectory
        do {
            let outputURL = try await Self.runPipeline(
                mode: mode, fullURL: fullURL, vocalURL: vocalURL,
                accompanimentURL: accompanimentURL, params: params,
                demucsURL: demucsURL, rvcURLs: rvcURLs,
                songsDirectory: songsDirectory
            ) { [weak self] stage, fraction in
                Task { @MainActor [weak self] in self?.setStage(stage, fraction) }
            }
            songLibrary.refresh()
            let song = Song(name: outputURL.lastPathComponent, url: outputURL)
            lastResult = song
            statusLine = "翻唱好了：《\(song.title)》。点播放听听，或发到对话里。"
        } catch let error as CoverError {
            statusLine = error.message
        } catch is CancellationError {
            statusLine = "已取消，临时文件清干净了。"
        } catch {
            statusLine = "转换没成：\(error.localizedDescription)"
        }
    }

    /// The heavy pipeline, off the main actor: separation ->
    /// voice conversion -> mix -> m4a export. Temp files live
    /// in a per-run directory removed on every exit path.
    nonisolated private static func runPipeline(
        mode: CoverMode, fullURL: URL?, vocalURL: URL?,
        accompanimentURL: URL?, params: CoverParams,
        demucsURL: URL?, rvcURLs: CoreMLRVCEngine.ModelURLs?,
        songsDirectory: URL,
        progress: @escaping (CoverStage, Double) -> Void
    ) async throws -> URL {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("mozhi-cover-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        // 1. Obtain vocal + accompaniment tracks.
        let vocalTrackURL: URL
        let accompanimentTrackURL: URL
        let title: String
        switch mode {
        case .stems:
            guard let vocalURL, let accompanimentURL else {
                throw CoverError.modelMissing("分轨模式要先分别选好人声轨和伴奏轨。")
            }
            vocalTrackURL = vocalURL
            accompanimentTrackURL = accompanimentURL
            title = (vocalURL.lastPathComponent as NSString).deletingPathExtension
        case .full:
            guard let fullURL else {
                throw CoverError.modelMissing("先选一首整曲。")
            }
            title = (fullURL.lastPathComponent as NSString).deletingPathExtension
            progress(.separating, 0)
            let engine: SeparationEngine
            if let demucsURL {
                engine = CoreMLDemucsEngine(modelURL: demucsURL)
            } else {
                engine = PlaceholderSeparationEngine()
            }
            let stereo = try await CoverAudio.decode(url: fullURL, sampleRate: 44100, channels: 2)
            let separated = try await engine.separate(stereo: stereo) { fraction in
                progress(.separating, fraction)
            }
            let separatedVocal = tempDirectory.appendingPathComponent("vocals.wav")
            let separatedAccompaniment = tempDirectory.appendingPathComponent("accompaniment.wav")
            try CoverAudio.writeWAV(channels: separated.vocals, sampleRate: 44100, to: separatedVocal)
            try CoverAudio.writeWAV(channels: separated.accompaniment, sampleRate: 44100,
                                    to: separatedAccompaniment)
            vocalTrackURL = separatedVocal
            accompanimentTrackURL = separatedAccompaniment
        }

        // 2. Voice conversion.
        let rvcEngine: RVCPhoneEngine
        if let rvcURLs {
            rvcEngine = CoreMLRVCEngine(urls: rvcURLs)
        } else {
            rvcEngine = PlaceholderRVCEngine()
        }
        progress(.features, 0)
        let converted40k = try await rvcEngine.convert(
            vocalURL: vocalTrackURL, params: params, progress: progress)

        // 3. Mix at 44.1 kHz stereo, then export m4a.
        progress(.mixing, 0)
        let vocal44 = try CoverAudio.resampleMono(converted40k, from: 40000, to: 44100)
        let accompaniment = try await CoverAudio.decode(
            url: accompanimentTrackURL, sampleRate: 44100, channels: 2)
        let vocalGain = Float(pow(10.0, params.vocalGainDB / 20.0))
        let accompanimentGain = Float(pow(10.0, params.accompanimentGainDB / 20.0))
        let frameCount = max(vocal44.count, accompaniment[0].count)
        var mixed = [[Float]](repeating: [Float](repeating: 0, count: frameCount), count: 2)
        for frame in 0..<frameCount {
            let vocal = frame < vocal44.count ? vocal44[frame] * vocalGain : 0
            for channel in 0..<2 {
                let backing = frame < accompaniment[channel].count
                    ? accompaniment[channel][frame] * accompanimentGain : 0
                mixed[channel][frame] = min(max(vocal + backing, -1), 1)
            }
        }
        progress(.mixing, 1)

        progress(.exporting, 0)
        let mixedWAV = tempDirectory.appendingPathComponent("mixed.wav")
        try CoverAudio.writeWAV(channels: mixed, sampleRate: 44100, to: mixedWAV)
        let outputURL = uniqueSongURL(title: title, in: songsDirectory)
        try await CoverAudio.exportM4A(from: mixedWAV, to: outputURL)
        progress(.exporting, 1)
        return outputURL
    }

    private func setStage(_ stage: CoverStage, _ fraction: Double) {
        self.stage = stage
        stageProgress = min(max(fraction, 0), 1)
        statusLine = "正在\(stage.rawValue)……"
    }

    nonisolated private static func uniqueSongURL(title: String, in directory: URL) -> URL {
        let fm = FileManager.default
        var candidate = directory
            .appendingPathComponent("\(title)-莫栀翻唱.m4a")
        var suffix = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = directory
                .appendingPathComponent("\(title)-莫栀翻唱\(suffix).m4a")
            suffix += 1
        }
        return candidate
    }

    /// Parses ```cover:歌名``` blocks from her reply.
    static func extractCoverBlocks(from text: String)
        -> (cleaned: String, titles: [String]) {
        var titles: [String] = []
        var cleaned = text
        let pattern = #"```cover:([^\n`]*)\n?```"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return (text, []) }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        for match in matches.reversed() {
            let title = nsText.substring(with: match.range(at: 1))
                .trimmingCharacters(in: .whitespaces)
            titles.insert(title, at: 0)
            cleaned = (cleaned as NSString).replacingCharacters(in: match.range, with: "")
        }
        return (cleaned.trimmingCharacters(in: .whitespacesAndNewlines), titles)
    }
}
