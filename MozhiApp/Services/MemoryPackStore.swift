import Foundation
import CryptoKit

/// Loads the bundled memory-pack.json at launch and owns
/// pack installation: manual import and SyncService's
/// verified hot-swap both land in Application Support, and
/// the newer pack wins on the next launch. Offline always
/// falls back to the last good pack (spec: 没网用上一版
/// 照常聊).
@MainActor
final class MemoryPackStore: ObservableObject {
    @Published private(set) var pack: MemoryPack?
    @Published private(set) var statusLine: String = "记忆包未加载"
    @Published private(set) var isSyncing = false

    private var installedPackURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask)[0]
        return support.appendingPathComponent("memory-pack.json")
    }

    func loadBundledPack() {
        // Prefer a previously synced pack when it is newer.
        if let installed = decode(at: installedPackURL),
           let bundled = decodeBundled(),
           installed.packVersion > bundled.packVersion {
            apply(installed, source: "已同步版")
            return
        }
        if let bundled = decodeBundled() {
            apply(bundled, source: "内置版")
        } else {
            statusLine = "内置记忆包读不到，聊天暂不可用"
        }
    }

    private func apply(_ pack: MemoryPack, source: String) {
        self.pack = pack
        statusLine = "记忆包 v\(pack.packVersion)（\(source)，事实卡 \(pack.factCardVersion) / 核心卡 \(pack.coreCardVersion)）"
    }

    private func decodeBundled() -> MemoryPack? {
        guard let url = Bundle.main.url(forResource: "memory-pack", withExtension: "json") else {
            return nil
        }
        return decode(at: url)
    }

    private func decode(at url: URL) -> MemoryPack? {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(MemoryPack.self, from: data),
              verifyChecksum(of: decoded, rawData: data) else {
            return nil
        }
        return decoded
    }

    /// Checksum = SHA-256 hex of a canonical payload string built
    /// field by field (language-neutral, so the Python generator
    /// and this check always agree). Field order and separators
    /// are fixed by docs/memory-pack-spec.md:
    /// fields joined by \u{3}, example pairs joined by \u{2},
    /// user/assistant inside a pair joined by \u{1}.
    func verifyChecksum(of pack: MemoryPack, rawData: Data) -> Bool {
        let examplesJoined = pack.examples
            .map { "\($0.user)\u{1}\($0.assistant)" }
            .joined(separator: "\u{2}")
        let fields: [String] = [
            String(pack.packVersion),
            pack.generatedAt,
            pack.factCardVersion,
            pack.coreCardVersion,
            pack.examplesVersion,
            pack.personaSummary,
            pack.factCard,
            pack.coreCard,
            examplesJoined,
            pack.state.moodDesc,
            pack.state.bodyDesc,
            pack.state.todayFocus,
            pack.state.lastDream,
            pack.sourceHashes.factCardSha256,
            pack.sourceHashes.coreCardSha256,
            pack.sourceHashes.examplesSha256
        ]
        let payload = fields.joined(separator: "\u{3}")
        let digest = SHA256.hash(data: Data(payload.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return hex == pack.checksum
    }

    /// Manual import (the current delivery route: iuL transfers
    /// memory-pack.json to the phone and picks it here). Verifies
    /// the checksum, refuses downgrades, hot-swaps on success;
    /// any failure keeps the current pack untouched. Returns an
    /// error line, or nil on success.
    func importPack(from pickedURL: URL) -> String? {
        let scoped = pickedURL.startAccessingSecurityScopedResource()
        defer { if scoped { pickedURL.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: pickedURL)
            let decoded = try JSONDecoder().decode(MemoryPack.self, from: data)
            guard verifyChecksum(of: decoded, rawData: data) else {
                statusLine = "导入的记忆包校验没过，没换"
                return "这个记忆包校验没过（文件可能损坏或不是云端生成的），没换。"
            }
            if let current = pack, decoded.packVersion < current.packVersion {
                statusLine = "导入的包比当前旧，没换"
                return "导入的是 v\(decoded.packVersion)，比当前的 v\(current.packVersion) 旧，没换。"
            }
            try FileManager.default.createDirectory(
                at: installedPackURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try data.write(to: installedPackURL, options: .atomic)
            apply(decoded, source: "刚导入")
            return nil
        } catch {
            statusLine = "记忆包导入没成，继续用当前包"
            return "导入没成：\(error.localizedDescription)"
        }
    }

    /// Outcome of a synced-pack install attempt (SyncService).
    enum SyncInstallResult {
        case updated(version: Int)
        case alreadyLatest
        case invalid
    }

    /// Verified hot-swap for a pack downloaded by SyncService:
    /// decode -> checksum -> require packVersion > current ->
    /// write Application Support -> apply. Any failure keeps
    /// the current pack untouched.
    func installSyncedData(_ data: Data) -> SyncInstallResult {
        guard let decoded = try? JSONDecoder().decode(MemoryPack.self, from: data),
              verifyChecksum(of: decoded, rawData: data) else {
            return .invalid
        }
        if let current = pack, decoded.packVersion <= current.packVersion {
            return .alreadyLatest
        }
        do {
            try FileManager.default.createDirectory(
                at: installedPackURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try data.write(to: installedPackURL, options: .atomic)
        } catch {
            return .invalid
        }
        apply(decoded, source: "刚同步")
        return .updated(version: decoded.packVersion)
    }

    /// Manual sync button: the real flow lives in SyncService
    /// (GitHub private-repo pull + journal push, 0.2.9).
    func syncNow() async {
        isSyncing = true
        defer { isSyncing = false }
        await SyncService.shared.syncNow()
        statusLine = SyncService.shared.statusLine
    }
}
