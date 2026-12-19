import Foundation

/// A file she created (note, checklist, article, code snippet),
/// stored under Documents/MozhiFiles/; chat exports (0.4.1)
/// live under Documents/Exports/.
struct CreatedFile: Identifiable, Equatable {
    var id: String { relativePath }
    let name: String
    let url: URL
    let sizeBytes: Int64
    let modifiedAt: Date

    /// Path form stored on ChatMessage.filePath
    /// ("MozhiFiles/…" or "Exports/…").
    let relativePath: String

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

    /// Chat exports (0.4.1): Documents/Exports/.
    var exportsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Exports", isDirectory: true)
    }

    func refresh() {
        files = scan(directory: filesDirectory, prefix: "MozhiFiles")
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    private func scan(directory: URL, prefix: String) -> [CreatedFile] {
        let fm = FileManager.default
        let contents = (try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles])) ?? []
        return contents.map { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return CreatedFile(name: url.lastPathComponent,
                               url: url,
                               sizeBytes: Int64(values?.fileSize ?? 0),
                               modifiedAt: values?.contentModificationDate ?? Date(),
                               relativePath: "\(prefix)/\(url.lastPathComponent)")
        }
    }

    /// Resolves a ChatMessage.filePath to a file on disk,
    /// including Exports/ files that are not in the
    /// MozhiFiles listing (0.4.1).
    func file(forRelativePath path: String) -> CreatedFile? {
        if let known = files.first(where: { $0.relativePath == path }) {
            return known
        }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return CreatedFile(name: url.lastPathComponent,
                           url: url,
                           sizeBytes: Int64(values?.fileSize ?? 0),
                           modifiedAt: values?.contentModificationDate ?? Date(),
                           relativePath: path)
    }

    // MARK: - Tool interface

    func listFiles() -> [CreatedFile] {
        refresh()
        return files
    }

    func readFile(name: String) throws -> String {
        let url = try url(for: name)
        if FileManager.default.fileExists(atPath: url.path) {
            return try String(contentsOf: url, encoding: .utf8)
        }
        // Exports live outside MozhiFiles (0.4.1).
        let exportURL = exportsDirectory.appendingPathComponent(Self.sanitizedName(name))
        guard FileManager.default.fileExists(atPath: exportURL.path) else {
            throw CreationError.notFound(name)
        }
        return try String(contentsOf: exportURL, encoding: .utf8)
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
        if let pending = pendingWrite {
            ApprovalLog.shared.record(
                title: pending.isEdit ? "她想改文件" : "她想写个文件",
                detail: "「\(pending.name)」",
                result: "已允许这项任务")
        }
        let cont = pendingContinuation
        pendingContinuation = nil
        cont?.resume(returning: true)
    }

    func rejectPendingWrite() {
        if let pending = pendingWrite {
            ApprovalLog.shared.record(
                title: pending.isEdit ? "她想改文件" : "她想写个文件",
                detail: "「\(pending.name)」",
                result: "已拒绝")
        }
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

    /// Direct write to a known URL (preview edits save back
    /// to the file's own location, Exports included).
    func writeDirect(to url: URL, content: String) throws {
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            throw CreationError.ioFailed(error.localizedDescription)
        }
        refresh()
    }

    /// Toggles a "- [ ]" / "- [x]" line and writes the file back.
    func toggleChecklistItem(file: CreatedFile, lineIndex: Int) {
        guard let text = try? String(contentsOf: file.url, encoding: .utf8) else { return }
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
        _ = try? writeDirect(to: file.url, content: lines.joined(separator: "\n"))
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

    // MARK: - Chat export (0.4.1, deterministic)

    /// He asked for the conversation itself as a file
    /// ("把对话打包发我"). Routed before generation:
    /// the export is built from the real local history
    /// by code, never written by the model — the 23:16
    /// test had her generate a long invented transcript
    /// (examples and cloud dialogue mixed in) that then
    /// truncated away.
    static func isChatExportIntent(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let recordWords = ["对话", "聊天记录", "聊天", "记录"]
        let actionWords = ["打包", "导出", "发我", "发给我", "发过来",
                           "发一份", "保存", "存成文件", "做成文件",
                           "整理成文件"]
        guard recordWords.contains(where: { t.contains($0) }) else { return false }
        return actionWords.contains(where: { t.contains($0) })
    }

    /// The export body: every real message verbatim with
    /// timestamps. System notices are local UI text, not
    /// conversation, and stay out. Media messages keep
    /// their text plus a bracketed path line.
    static func chatExportMarkdown(messages: [ChatMessage], exportedAt: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let visible = messages.filter { $0.role != .system }
        var lines = ["# 莫栀和 iuL 的对话记录", "",
                     "导出时间：\(formatter.string(from: exportedAt))，共 \(visible.count) 条。", ""]
        for message in visible {
            let who = message.role == .iuL ? "iuL" : "莫栀"
            lines.append("**\(who)**（\(formatter.string(from: message.createdAt))）")
            lines.append("")
            lines.append(message.text)
            if let path = message.imagePath {
                lines.append("")
                lines.append("[图片：\(path)]")
            }
            if let path = message.filePath {
                lines.append("")
                lines.append("[文件：\(path)]")
            }
            if let path = message.audioPath {
                lines.append("")
                lines.append("[语音：\(path)]")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// Writes the export under Documents/Exports/ as
    /// chat-YYYYMMDD-HHmm.md. His explicit request is
    /// the approval, so this writes directly (no
    /// confirmation sheet) and lands as a file card.
    func writeExport(content: String, now: Date = Date(),
                     namePrefix: String = "chat") throws -> CreatedFile {
        let fm = FileManager.default
        try fm.createDirectory(at: exportsDirectory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        let base = "\(namePrefix)-\(formatter.string(from: now))"
        var name = "\(base).md"
        var suffix = 2
        while fm.fileExists(atPath: exportsDirectory.appendingPathComponent(name).path) {
            name = "\(base)-\(suffix).md"
            suffix += 1
        }
        let url = exportsDirectory.appendingPathComponent(name)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            throw CreationError.ioFailed(error.localizedDescription)
        }
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return CreatedFile(name: name,
                           url: url,
                           sizeBytes: Int64(values?.fileSize ?? 0),
                           modifiedAt: values?.contentModificationDate ?? now,
                           relativePath: "Exports/\(name)")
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
