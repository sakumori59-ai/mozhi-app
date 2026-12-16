import Foundation
import UIKit

/// The vision boundary the engine calls: describe an image in
/// words she can react to. The real route is llama.cpp mtmd
/// (vision GGUF + mmproj projector, imported like the chat
/// model). Until the mtmd Swift binding is wired, the
/// placeholder answers honestly instead of pretending to see.
protocol VisionServicing: AnyObject {
    /// True only when a vision model + projector are imported
    /// AND the mtmd binding can actually run them.
    var isReady: Bool { get }
    var statusLine: String { get }
    func describe(image: UIImage, prompt: String) async -> String
}

struct VisionModelFile: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let url: URL
    let isProjector: Bool
    var sizeText: String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

/// Placeholder engine: no fake seeing. Tells iuL plainly that
/// the vision model is not in yet and asks him to describe.
final class PlaceholderVisionEngine: VisionServicing {
    var isReady: Bool { false }
    var statusLine: String { "视觉模型还没导入，我暂时看不懂图。" }

    func describe(image: UIImage, prompt: String) async -> String {
        "图我收到了，但视觉模型还没导入，我看不懂画面。你跟我说说图里是什么，我陪你聊。等视觉模型装好，我就能自己看了。"
    }
}

/// Owns vision-model files and routes describe() to the real
/// engine when available. Model files share the LLM import
/// route (Documents/Models): a vision GGUF plus its
/// *mmproj*.gguf projector. The mtmd binding itself is the
/// remaining wiring step; file recognition and the full UI
/// path (chat photo, browser frame) are live now.
@MainActor
final class VisionService: ObservableObject, VisionServicing {
    static let shared = VisionService()

    @Published private(set) var modelFiles: [VisionModelFile] = []
    private let placeholder = PlaceholderVisionEngine()

    private init() {
        refresh()
    }

    var modelsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Models", isDirectory: true)
    }

    var projector: VisionModelFile? {
        modelFiles.first { $0.isProjector }
    }

    var visionModel: VisionModelFile? {
        modelFiles.first { !$0.isProjector }
    }

    /// Files present but binding not wired yet: honest in-between
    /// state, distinct from "no files at all".
    var hasFiles: Bool { projector != nil && visionModel != nil }

    var isReady: Bool { false }  // flips when mtmd binding lands

    var statusLine: String {
        if hasFiles {
            return "视觉模型文件已导入（\(visionModel?.name ?? "") + 投影器），看图引擎还在接线，接好就能看。"
        }
        if projector != nil {
            return "投影器（mmproj）已导入，还差视觉模型 GGUF。"
        }
        if visionModel != nil {
            return "视觉模型已导入，还差投影器文件（文件名带 mmproj 的 .gguf）。"
        }
        return "视觉模型还没导入，我暂时看不懂图。模型在电脑下好传手机，从这里导入视觉 GGUF 和 mmproj 投影器。"
    }

    func describe(image: UIImage, prompt: String) async -> String {
        // mtmd route reserved: when the binding lands, this
        // dispatches to MtmdVisionEngine(model:projector:) and
        // returns its real description. Until then, honest
        // placeholder — never a fabricated description.
        await placeholder.describe(image: image, prompt: prompt)
    }

    // MARK: - File management (shared Models directory)

    func refresh() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var found: [VisionModelFile] = []
        for dir in [modelsDirectory, docs] {
            let contents = (try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles])) ?? []
            for url in contents where url.pathExtension.lowercased() == "gguf" {
                let name = url.lastPathComponent
                let lower = name.lowercased()
                let isProjector = lower.contains("mmproj")
                let looksVision = isProjector
                    || lower.contains("vl") || lower.contains("vision")
                    || lower.contains("llava") || lower.contains("minicpm-v")
                guard looksVision else { continue }
                if !found.contains(where: { $0.name == name }) {
                    found.append(VisionModelFile(name: name, url: url,
                                                 isProjector: isProjector))
                }
            }
        }
        modelFiles = found.sorted { $0.name < $1.name }
    }

    /// Imports a vision GGUF or mmproj file into Documents/Models.
    /// Returns an error line, or nil on success.
    func importVisionFile(from url: URL) -> String? {
        let name = url.lastPathComponent
        guard name.lowercased().hasSuffix(".gguf") else {
            return "视觉模型文件要是 .gguf。"
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try FileManager.default.createDirectory(at: modelsDirectory,
                                                    withIntermediateDirectories: true)
            let destination = modelsDirectory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: url, to: destination)
            refresh()
            return nil
        } catch {
            return "导入没成：\(error.localizedDescription)"
        }
    }

    func delete(_ file: VisionModelFile) {
        try? FileManager.default.removeItem(at: file.url)
        refresh()
    }

    /// Saves a chat photo into Documents/Images and returns its
    /// Documents-relative path for ChatMessage.imagePath.
    static func saveChatImage(_ image: UIImage) -> String? {
        guard let data = image.jpegData(compressionQuality: 0.85) else { return nil }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "chat-\(Int(Date().timeIntervalSince1970)).jpg"
        let url = dir.appendingPathComponent(name)
        guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return "Images/\(name)"
    }
}
