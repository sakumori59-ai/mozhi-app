import Foundation

/// Owns the GGUF model files in Documents. The model is downloaded
/// on the PC and transferred to the phone (iuL: phone data is
/// expensive, one download only); the app imports it via the file
/// picker and never downloads a model itself. Files dropped into
/// Documents through the Files app are picked up by the same scan.
@MainActor
final class ModelStore: ObservableObject {
    static let shared = ModelStore()

    struct ModelFile: Identifiable, Equatable {
        var id: String { name }
        let name: String
        let url: URL
        let sizeBytes: Int64
        let modifiedAt: Date

        var sizeText: String {
            ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
        }

        /// Filename-based role, mirroring VisionService's rules.
        /// Only `.chat` files may be selected as the chat model:
        /// a projector or vision GGUF picked as the LLM cannot
        /// generate text (2026-12-17: importing the mmproj file
        /// auto-selected it and displaced the chat model).
        enum Kind { case chat, vision, projector }

        var kind: Kind {
            let lower = name.lowercased()
            if lower.contains("mmproj") { return .projector }
            if lower.contains("vl") || lower.contains("vision")
                || lower.contains("llava") || lower.contains("minicpm-v") {
                return .vision
            }
            return .chat
        }

        var isChatModel: Bool { kind == .chat }

        var kindLabel: String {
            switch kind {
            case .chat: return "聊天模型"
            case .vision: return "视觉模型"
            case .projector: return "投影器"
            }
        }

        /// Quantization label with its speed trade-off (0.2.9
        /// Q6 support): Q6 is the same model at higher
        /// precision — a bit smarter, roughly 30% slower.
        var quantLabel: String {
            let upper = name.uppercased()
            if upper.contains("Q6") { return "Q6 · 更聪明，慢约三成" }
            if upper.contains("Q4") { return "Q4 · 快" }
            if upper.contains("Q8") { return "Q8 · 最准，最慢" }
            return ""
        }
    }

    @Published private(set) var models: [ModelFile] = []
    @Published private(set) var selectedName: String?
    @Published private(set) var statusLine: String = "模型还没导入"

    private let selectionKey = "selectedModelName"

    private init() {
        selectedName = UserDefaults.standard.string(forKey: selectionKey)
        refresh()
    }

    var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Shared home for every GGUF import (chat, vision,
    /// projector): the generic importer and the vision
    /// importer both land files here, and both stores scan
    /// here plus the Documents root (where older builds put
    /// generic imports), so a file imported through either
    /// route is recognized by both without re-importing.
    var modelsDirectory: URL {
        documentsURL.appendingPathComponent("Models", isDirectory: true)
    }

    /// The model the engine should load: the selected chat file
    /// when it exists, otherwise the most recently modified
    /// chat GGUF. Vision/projector files are never eligible.
    var currentModelURL: URL? {
        if let selectedName,
           let match = models.first(where: { $0.name == selectedName && $0.isChatModel }) {
            return match.url
        }
        return models.max(by: { $0.modifiedAt < $1.modifiedAt })?.url
    }

    var currentModel: ModelFile? {
        guard let url = currentModelURL else { return nil }
        return models.first { $0.url == url }
    }

    /// Every GGUF the shared scan can see: Documents/Models
    /// first, then the Documents root (older generic imports
    /// landed there), deduped by filename. VisionService
    /// classifies the same scan for its pair detection.
    nonisolated static func scanAllGGUFs() -> [ModelFile] {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var found: [ModelFile] = []
        for dir in [docs.appendingPathComponent("Models", isDirectory: true), docs] {
            let contents = (try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles])) ?? []
            for url in contents where url.pathExtension.lowercased() == "gguf" {
                let name = url.lastPathComponent
                guard !found.contains(where: { $0.name == name }) else { continue }
                let values = try? url.resourceValues(
                    forKeys: [.fileSizeKey, .contentModificationDateKey])
                found.append(ModelFile(
                    name: name,
                    url: url,
                    sizeBytes: Int64(values?.fileSize ?? 0),
                    modifiedAt: values?.contentModificationDate ?? .distantPast))
            }
        }
        return found.sorted { $0.name < $1.name }
    }

    func refresh() {
        // Chat list only: vision/projector GGUFs live in the
        // vision section (VisionService scans them separately)
        // and must not appear here as selectable chat models.
        models = Self.scanAllGGUFs().filter { $0.isChatModel }
        // Heal a selection left pointing at a vision/projector
        // file by an older build: fall back to the most
        // recently modified chat model and persist it, so
        // upgrading fixes the state without iuL having to
        // tap anything.
        if let selectedName,
           !models.contains(where: { $0.name == selectedName }) {
            if let recent = models.max(by: { $0.modifiedAt < $1.modifiedAt }) {
                self.selectedName = recent.name
                UserDefaults.standard.set(recent.name, forKey: selectionKey)
            } else {
                self.selectedName = nil
                UserDefaults.standard.removeObject(forKey: selectionKey)
            }
        }
        if let current = currentModel {
            statusLine = "聊天模型 \(current.name)（\(current.sizeText)）已就绪"
        } else {
            statusLine = "聊天模型还没导入。电脑下好 GGUF 传到手机，在这里导入。视觉和投影文件在下面「看懂图片」那一节，不会顶掉聊天模型。"
        }
    }

    func select(_ model: ModelFile) {
        guard model.isChatModel else { return }
        selectedName = model.name
        UserDefaults.standard.set(model.name, forKey: selectionKey)
        refresh()
    }

    /// Copies a picked .gguf into Documents/Models
    /// (security-scoped), the directory both stores scan.
    /// Chat files become the selected chat model; vision and
    /// projector files are copied for VisionService to find
    /// but never displace the chat selection. VisionService
    /// is refreshed either way, so a pair imported through
    /// this generic route is recognized immediately (the
    /// 2026-12-17 bug: vision files imported here stayed
    /// invisible to the vision pair check). Returns an error
    /// message on failure.
    func importModel(from pickedURL: URL) -> String? {
        let scoped = pickedURL.startAccessingSecurityScopedResource()
        defer { if scoped { pickedURL.stopAccessingSecurityScopedResource() } }
        let destination = modelsDirectory.appendingPathComponent(pickedURL.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: modelsDirectory,
                                                    withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: pickedURL, to: destination)
        } catch {
            return "模型导入没成：\(error.localizedDescription)"
        }
        let imported = ModelFile(name: destination.lastPathComponent,
                                 url: destination, sizeBytes: 0, modifiedAt: Date())
        if imported.isChatModel {
            selectedName = destination.lastPathComponent
            UserDefaults.standard.set(selectedName, forKey: selectionKey)
        }
        refresh()
        VisionService.shared.refresh()
        return nil
    }

    func delete(_ model: ModelFile) {
        try? FileManager.default.removeItem(at: model.url)
        if selectedName == model.name {
            selectedName = nil
            UserDefaults.standard.removeObject(forKey: selectionKey)
        }
        refresh()
        VisionService.shared.refresh()
    }
}
