import Foundation

/// A file she created (note, checklist, article, code snippet),
/// stored under Documents/MozhiFiles/.
struct CreatedFile: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let url: URL
    let sizeBytes: Int64
    let modifiedAt: Date

    /// Path form stored on ChatMessage.filePath.
    var relativePath: String { "MozhiFiles/\(name)" }

    var isChecklist: Bool { name.lowercased().hasSuffix(".md") }
}

/// The creation-tool boundary the engine calls, mirroring the PC
/// agent's file tools. Writes by her require iuL's confirmation
/// (PC rule: 写前他点头); iuL's own edits in the UI save directly.
protocol CreationTooling: AnyObject {
    func listFiles() -> [CreatedFile]
    func readFile(name: String) throws -> String
    /// Her write path: asks iuL first, writes only on approval.
    func requestCreate(name: String, content: String) async -> CreatedFile?
    func requestEdit(name: String, content: String) async -> CreatedFile?
}

enum CreationError: LocalizedError {
    case invalidName
    case notFound(String)
    case ioFailed(String)
    var errorDescription: String? {
        switch self {
        case .invalidName: return "文件名不合规（不能带路径分隔符）。"
        case .notFound(let name): return "文件 \(name) 不存在。"
        case .ioFailed(let detail): return "文件操作失败：\(detail)"
        }
    }
}

@MainActor
final class CreationTools: ObservableObject, CreationTooling {
    static let shared = CreationTools()

    @Published private(set) var files: [CreatedFile] = []

    /// Pending write awaiting iuL's nod (confirmation UI binds here).
    struct PendingWrite: Identifiable {
        let id = UUID()
        let name: String
        let content: String
        let isEdit: Bool
        var preview: String { String(content.prefix(240)) }
    }
    @Published var pendingWrite: PendingWrite?
    private var pendingContinuation: CheckedContinuation<Bool, Never>?

    private init() {
        try? FileManager.default.createDirectory(at: filesDirectory,
                                                 withIntermediateDirectories: true)
        refresh()
    }

    var filesDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MozhiFiles", isDirectory: true)
    }

    func refresh() {
        let fm = FileManager.default
        let contents = (try? fm.contentsOfDirectory(
            at: filesDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles])) ?? []
        files = contents.map { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return CreatedFile(name: url.lastPathComponent,
                               url: url,
                               sizeBytes: Int64(values?.fileSize ?? 0),
                               modifiedAt: values?.contentModificationDate ?? Date())
        }.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    // MARK: - Tool interface

    func listFiles() -> [CreatedFile] {
        refresh()
        return files
    }

    func readFile(name: String) throws -> String {
        let url = try url(for: name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CreationError.notFound(name)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    func requestCreate(name: String, content: String) async -> CreatedFile? {
        await requestWrite(name: name, content: content, isEdit: false)
    }

    func requestEdit(name: String, content: String) async -> CreatedFile? {
        await requestWrite(name: name, content: content, isEdit: true)
    }

    private func requestWrite(name: String, content: String, isEdit: Bool) async -> CreatedFile? {
        let cleanName = Self.sanitizedName(name)
        let approved = await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                pendingContinuation = cont
                pendingWrite = PendingWrite(name: cleanName, content: content, isEdit: isEdit)
            }
        } onCancel: {
            // Stop button while the confirmation is up: treat as "no".
            Task { @MainActor [weak self] in self?.rejectPendingWrite() }
        }
        pendingWrite = nil
        guard approved else { return nil }
        return try? writeDirect(name: cleanName, content: content)
    }

    /// Confirmation UI callbacks (idempotent: first answer wins).
    func confirmPendingWrite() {
        let cont = pendingContinuation
        pendingContinuation = nil
        cont?.resume(returning: true)
    }

    func rejectPendingWrite() {
        let cont = pendingContinuation
        pendingContinuation = nil
        cont?.resume(returning: false)
    }

    // MARK: - Direct writes (iuL's own UI edits)

    @discardableResult
    func writeDirect(name: String, content: String) throws -> CreatedFile {
        let url = try url(for: name)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            throw CreationError.ioFailed(error.localizedDescription)
        }
        refresh()
        guard let file = files.first(where: { $0.name == url.lastPathComponent }) else {
            throw CreationError.ioFailed("写完读不回来")
        }
        return file
    }

    func delete(_ file: CreatedFile) {
        try? FileManager.default.removeItem(at: file.url)
        refresh()
    }

    /// Toggles a "- [ ]" / "- [x]" line and writes the file back.
    func toggleChecklistItem(file: CreatedFile, lineIndex: Int) {
        guard let text = try? readFile(name: file.name) else { return }
        var lines = text.components(separatedBy: "\n")
        guard lines.indices.contains(lineIndex) else { return }
        let line = lines[lineIndex]
        if line.contains("- [ ]") {
            lines[lineIndex] = line.replacingOccurrences(of: "- [ ]", with: "- [x]")
        } else if line.contains("- [x]") {
            lines[lineIndex] = line.replacingOccurrences(of: "- [x]", with: "- [ ]")
        } else if line.contains("- [X]") {
            lines[lineIndex] = line.replacingOccurrences(of: "- [X]", with: "- [ ]")
        } else {
            return
        }
        _ = try? writeDirect(name: file.name, content: lines.joined(separator: "\n"))
    }

    // MARK: - Helpers

    private func url(for name: String) throws -> URL {
        let clean = Self.sanitizedName(name)
        guard !clean.isEmpty else { throw CreationError.invalidName }
        return filesDirectory.appendingPathComponent(clean)
    }

    /// File names only: no path separators, default .md extension.
    static func sanitizedName(_ name: String) -> String {
        var clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        clean = clean.replacingOccurrences(of: "/", with: "-")
        clean = clean.replacingOccurrences(of: "\\", with: "-")
        clean = clean.replacingOccurrences(of: ":", with: "-")
        if clean.isEmpty { clean = "未命名笔记" }
        if !clean.contains(".") { clean += ".md" }
        return clean
    }

    /// Extracts ```file:名称.md fenced blocks from her reply.
    /// Returns the reply text with blocks removed plus the blocks.
    static func extractFileBlocks(from text: String) -> (cleaned: String, blocks: [(name: String, content: String)]) {
        var blocks: [(name: String, content: String)] = []
        var cleaned = text
        let pattern = #"```file:([^\n`]+)\n([\s\S]*?)```"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return (text, [])
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        for match in matches.reversed() {
            let name = nsText.substring(with: match.range(at: 1))
                .trimmingCharacters(in: .whitespaces)
            let content = nsText.substring(with: match.range(at: 2))
            blocks.insert((name: name, content: content), at: 0)
            cleaned = (cleaned as NSString).replacingCharacters(in: match.range, with: "")
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned, blocks)
    }
}
