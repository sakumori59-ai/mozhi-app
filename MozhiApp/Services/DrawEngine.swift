import Foundation
import UIKit

/// Drawing parameters, mirroring the PC draw_image tool and the
/// Draw Things parameter set. Model selection follows the PC
/// rule: characters/anime -> WAI + Xerganea; still life /
/// photoreal -> RealVisXL. The draw page may override manually.
struct DrawParams {
    var prompt: String
    var negative: String = "lowres, bad anatomy, bad hands, text, watermark"
    var model: String = "WAI"          // "WAI" | "RealVisXL"
    var lora: String = "Xerganea"      // "Xerganea" | "无"
    var loraWeight: Double = 0.7
    var steps: Int = 28
    var cfg: Double = 6.0
    var sampler: String = "euler_ancestral"
    var width: Int = 512
    var height: Int = 768
    var seed: Int? = nil               // nil = random

    /// Auto-pick by subject, same rule as the PC draw tool.
    static func auto(prompt: String) -> DrawParams {
        let stillLifeHints = ["花", "栀子", "静物", "瓶", "雪", "风景", "桌", "窗", "茶", "杯"]
        let isStillLife = stillLifeHints.contains { prompt.contains($0) }
        if isStillLife {
            return DrawParams(prompt: prompt,
                              negative: "lowres, blurry, text, watermark, deformed",
                              model: "RealVisXL", lora: "无", loraWeight: 0,
                              steps: 30, cfg: 5.0, sampler: "dpmpp_2m",
                              width: 832, height: 1216)
        }
        return DrawParams(prompt: prompt)
    }
}

struct DrawResult {
    /// Path relative to Documents (ChatMessage.imagePath form).
    var imagePath: String
    var note: String
}

enum DrawError: LocalizedError {
    case generationFailed(String)
    var errorDescription: String? {
        switch self {
        case .generationFailed(let detail): return "画图失败：\(detail)"
        }
    }
}

/// The drawing boundary. PlaceholderDrawEngine proves the full
/// chain this round; the CoreML implementation (WAI + Xerganea
/// LoRA, then RealVisXL) replaces it without UI changes.
protocol DrawEngine: AnyObject {
    var isReady: Bool { get }
    func generate(params: DrawParams) async throws -> DrawResult
}

/// Placeholder: renders a labeled card PNG into Documents/draws/
/// so in-chat drawing, the draw page, and image rendering all
/// run end to end before the CoreML model pack lands.
final class PlaceholderDrawEngine: DrawEngine {
    var isReady: Bool { false }   // real model pack not imported yet

    func generate(params: DrawParams) async throws -> DrawResult {
        let width = min(max(params.width, 256), 1024)
        let height = min(max(params.height, 256), 1024)
        let size = CGSize(width: width, height: height)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: [UIColor(red: 0.96, green: 0.95, blue: 0.93, alpha: 1).cgColor,
                                               UIColor(red: 0.85, green: 0.88, blue: 0.84, alpha: 1).cgColor] as CFArray,
                                      locations: [0, 1])!
            ctx.cgContext.drawLinearGradient(gradient,
                                             start: .zero,
                                             end: CGPoint(x: 0, y: size.height),
                                             options: [])
            let title = "画图模型待导入"
            let body = """
            想画的是：\(params.prompt)
            底模 \(params.model) · LoRA \(params.lora) \(String(format: "%.2f", params.loraWeight))
            步数 \(params.steps) · CFG \(String(format: "%.1f", params.cfg)) · \(params.sampler)
            CoreML 模型包到了，这里就是真图。
            """
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 34, weight: .semibold),
                .foregroundColor: UIColor.darkText
            ]
            let bodyAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 20),
                .foregroundColor: UIColor.darkGray
            ]
            title.draw(in: CGRect(x: 32, y: 40, width: size.width - 64, height: 48),
                       withAttributes: titleAttrs)
            body.draw(in: CGRect(x: 32, y: 110, width: size.width - 64, height: size.height - 150),
                      withAttributes: bodyAttrs)
        }
        guard let png = image.pngData() else {
            throw DrawError.generationFailed("占位图生成失败")
        }
        let relative = try Self.save(png: png)
        return DrawResult(imagePath: relative,
                          note: "画图模型包还没到，先给你占位卡。想画的是「\(params.prompt)」，包一到就真画。")
    }

    static func save(png: Data) throws -> String {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let drawsDir = documents.appendingPathComponent("draws", isDirectory: true)
        try FileManager.default.createDirectory(at: drawsDir, withIntermediateDirectories: true)
        let name = "draw-\(UUID().uuidString).png"
        try png.write(to: drawsDir.appendingPathComponent(name), options: .atomic)
        return "draws/\(name)"
    }
}
