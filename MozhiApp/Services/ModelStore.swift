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

        var sizeText: String {
            ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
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

    /// The model the engine should load: the selected file when it
    /// exists, otherwise the first GGUF found.
    var currentModelURL: URL? {
        if let selectedName,
           let match = models.first(where: { $0.name == selectedName }) {
            return match.url
        }
        return models.first?.url
    }

    var currentModel: ModelFile? {
        guard let url = currentModelURL else { return nil }
        return models.first { $0.url == url }
    }

    func refresh() {
        let fm = FileManager.default
        let contents = (try? fm.contentsOfDirectory(
            at: documentsURL,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles])) ?? []
        models = contents
            .filter { $0.pathExtension.lowercased() == "gguf" }
            .map { url in
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return ModelFile(name: url.lastPathComponent, url: url, sizeBytes: Int64(size))
            }
            .sorted { $0.name < $1.name }
        if let current = currentModel {
            statusLine = "模型 \(current.name)（\(current.sizeText)）已就绪"
        } else {
            statusLine = "模型还没导入。电脑下好 GGUF 传到手机，在这里导入。"
        }
    }

    func select(_ model: ModelFile) {
        selectedName = model.name
        UserDefaults.standard.set(model.name, forKey: selectionKey)
        refresh()
    }

    /// Copies a picked .gguf into Documents (security-scoped) and
    /// selects it. Returns an error message on failure.
    func importModel(from pickedURL: URL) -> String? {
        let scoped = pickedURL.startAccessingSecurityScopedResource()
        defer { if scoped { pickedURL.stopAccessingSecurityScopedResource() } }
        let destination = documentsURL.appendingPathComponent(pickedURL.lastPathComponent)
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: pickedURL, to: destination)
        } catch {
            return "模型导入没成：\(error.localizedDescription)"
        }
        selectedName = destination.lastPathComponent
        UserDefaults.standard.set(selectedName, forKey: selectionKey)
        refresh()
        return nil
    }

    func delete(_ model: ModelFile) {
        try? FileManager.default.removeItem(at: model.url)
        if selectedName == model.name {
            selectedName = nil
            UserDefaults.standard.removeObject(forKey: selectionKey)
        }
        refresh()
    }
}
