import Foundation
import UIKit
import ImageIO
import AVFoundation
import UniformTypeIdentifiers

/// GIF making for the phone app (spec: 手机 GIF 功能).
/// Three sources share one encoder:
///  - several still images stitched into a looping GIF,
///  - one still image with a slow push-in (镜头动效, not real motion),
///  - a video clip sampled into frames.
/// True animation generation still happens on the PC; the phone
/// only stitches, samples and plays.
enum GifLoopMode: String, CaseIterable, Identifiable {
    case forward = "正放循环"
    case pingPong = "往返不跳帧"
    var id: String { rawValue }
}

struct GifOptions {
    var fps: Int = 12                 // 8 / 12 / 15
    var width: Int = 720              // 480 / 720
    var loopMode: GifLoopMode = .pingPong
    var frameCount: Int = 24          // push-in & video sampling, 12...48
    var pushIn: Double = 0.10         // push-in zoom amount, 0.04...0.20
}

enum GifError: LocalizedError {
    case noFrames
    case encodeFailed
    case videoUnreadable
    case cancelled

    var errorDescription: String? {
        switch self {
        case .noFrames: return "还没有可用的画面，先选图或视频。"
        case .encodeFailed: return "GIF 没做成，换个参数再试一次。"
        case .videoUnreadable: return "这个视频读不出来，换一段试试。"
        case .cancelled: return "已取消，没有留下半成品。"
        }
    }
}

/// Thread-safe cancellation bridge for the detached encoder.
final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }
    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }
}

enum GifMaker {
    /// Documents/GIFs — finished GIFs live here and are shown in chat
    /// by relative path ("GIFs/<name>.gif").
    static var gifDirectory: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GIFs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func relativePath(for url: URL) -> String {
        "GIFs/\(url.lastPathComponent)"
    }

    static func fileSizeMB(_ url: URL) -> Double {
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)??.doubleValue ?? 0
        return bytes / 1_000_000
    }

    // MARK: - Sources

    /// Stitch still images. Images are normalized to the target width
    /// (aspect kept, height rounded to even) so frames line up.
    static func makeGIF(fromImages images: [UIImage],
                        options: GifOptions,
                        progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard !images.isEmpty else { throw GifError.noFrames }
        let frames = images.compactMap { resized($0, targetWidth: options.width) }
        guard !frames.isEmpty else { throw GifError.noFrames }
        progress(0.15)
        return try await encode(frames: frames, options: options, progress: progress)
    }

    /// One image, slow push-in. The crop window shrinks toward the
    /// centre (slightly upward, where faces usually are) across
    /// `frameCount` frames. This is camera motion only; the UI says so.
    static func makePushInGIF(from image: UIImage,
                              options: GifOptions,
                              progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let count = min(max(options.frameCount, 12), 48)
        let zoom = min(max(options.pushIn, 0.04), 0.20)
        var frames: [UIImage] = []
        frames.reserveCapacity(count)
        for i in 0..<count {
            try Task.checkCancellation()
            let t = count == 1 ? 0 : Double(i) / Double(count - 1)
            let scale = 1.0 + zoom * t
            guard let frame = pushInFrame(image, scale: scale, targetWidth: options.width) else {
                throw GifError.encodeFailed
            }
            frames.append(frame)
            progress(0.05 + 0.55 * Double(i + 1) / Double(count))
        }
        return try await encode(frames: frames, options: options, progress: progress)
    }

    /// Sample a video clip into `frameCount` evenly spaced frames.
    static func makeGIF(fromVideo url: URL,
                        options: GifOptions,
                        progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        guard seconds.isFinite, seconds > 0 else { throw GifError.videoUnreadable }
        let count = min(max(options.frameCount, 12), 48)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
        var frames: [UIImage] = []
        frames.reserveCapacity(count)
        for i in 0..<count {
            try Task.checkCancellation()
            // Stay inside the clip: first frame a hair after 0, last a
            // hair before the end, so generators never return black.
            let t = seconds * (Double(i) + 0.5) / Double(count)
            let time = CMTime(seconds: t, preferredTimescale: 600)
            let cg = try await generator.image(at: time).image
            let image = UIImage(cgImage: cg)
            if let frame = resized(image, targetWidth: options.width) {
                frames.append(frame)
            }
            progress(0.05 + 0.55 * Double(i + 1) / Double(count))
        }
        guard !frames.isEmpty else { throw GifError.videoUnreadable }
        return try await encode(frames: frames, options: options, progress: progress)
    }

    // MARK: - Encoding

    /// Ping-pong sequence: forward frames then the middle frames in
    /// reverse, so the loop point has no jump and no doubled frame.
    static func sequencedFrames(_ frames: [UIImage], loopMode: GifLoopMode) -> [UIImage] {
        switch loopMode {
        case .forward:
            return frames
        case .pingPong:
            guard frames.count > 2 else { return frames }
            let back = Array(frames.dropFirst().dropLast().reversed())
            return frames + back
        }
    }

    private static func encode(frames: [UIImage],
                               options: GifOptions,
                               progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let sequenced = sequencedFrames(frames, loopMode: options.loopMode)
        guard !sequenced.isEmpty else { throw GifError.noFrames }
        let name = "mozhi-\(Int(Date().timeIntervalSince1970)).gif"
        let finalURL = gifDirectory.appendingPathComponent(name)
        let tempURL = gifDirectory.appendingPathComponent(".\(name).part")
        let delay = 1.0 / Double(max(options.fps, 1))
        // Unstructured tasks do not inherit cancellation, so bridge
        // the caller's cancellation into the detached encoder by hand.
        let flag = CancellationFlag()
        do {
            try await withTaskCancellationHandler {
                try await Task.detached(priority: .userInitiated) {
                    guard let dest = CGImageDestinationCreateWithURL(
                        tempURL as CFURL, UTType.gif.identifier as CFString, sequenced.count, nil)
                    else { throw GifError.encodeFailed }
                    let gifProps: [CFString: Any] = [
                        kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
                    ]
                    CGImageDestinationSetProperties(dest, gifProps as CFDictionary)
                    let frameProps: [CFString: Any] = [
                        kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]
                    ]
                    for (i, frame) in sequenced.enumerated() {
                        if flag.isCancelled { throw GifError.cancelled }
                        guard let cg = frame.cgImage else { continue }
                        CGImageDestinationAddImage(dest, cg, frameProps as CFDictionary)
                        progress(0.6 + 0.4 * Double(i + 1) / Double(sequenced.count))
                    }
                    guard CGImageDestinationFinalize(dest) else { throw GifError.encodeFailed }
                }.value
            } onCancel: {
                flag.cancel()
            }
        } catch GifError.cancelled {
            try? FileManager.default.removeItem(at: tempURL)
            throw GifError.cancelled
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
        try? FileManager.default.removeItem(at: finalURL)
        try FileManager.default.moveItem(at: tempURL, to: finalURL)
        progress(1.0)
        return finalURL
    }

    // MARK: - Frame helpers

    static func resized(_ image: UIImage, targetWidth: Int) -> UIImage? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = CGFloat(targetWidth) / size.width
        var height = (size.height * scale).rounded()
        if height.truncatingRemainder(dividingBy: 2) != 0 { height += 1 }
        let target = CGSize(width: CGFloat(targetWidth), height: max(height, 2))
        let renderer = UIGraphicsImageRenderer(size: target)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    private static func pushInFrame(_ image: UIImage, scale: Double, targetWidth: Int) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let cropW = w / CGFloat(scale), cropH = h / CGFloat(scale)
        // Centre horizontally; bias the window a little upward.
        let x = (w - cropW) / 2
        let y = (h - cropH) * 0.38
        guard let cropped = cg.cropping(to: CGRect(x: x, y: y, width: cropW, height: cropH)) else {
            return nil
        }
        return resized(UIImage(cgImage: cropped), targetWidth: targetWidth)
    }

    /// Decode a GIF file into an animated UIImage for in-app preview
    /// and chat rendering (UIImage(contentsOfFile:) shows frame 1 only).
    static func animatedImage(at url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return UIImage(contentsOfFile: url.path) }
        var frames: [UIImage] = []
        var total: Double = 0
        for i in 0..<count {
            guard let cg = CGImageSourceCreateImageAtIndex(source, i, nil) else { continue }
            frames.append(UIImage(cgImage: cg))
            if let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any],
               let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any],
               let delay = gif[kCGImagePropertyGIFDelayTime] as? Double {
                total += delay
            } else {
                total += 0.1
            }
        }
        guard !frames.isEmpty else { return nil }
        return UIImage.animatedImage(with: frames, duration: max(total, 0.1))
    }
}
