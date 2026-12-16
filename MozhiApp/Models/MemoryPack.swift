import Foundation

/// In-memory mirror of memory-pack.json (see docs/memory-pack-spec.md).
/// The pack is the phone equivalent of the PC wake injection:
/// fact card -> system prompt, core card -> depth-1 injection,
/// examples -> few-shot turns, state -> today's wake lines.
struct MemoryPack: Codable, Equatable {
    struct Example: Codable, Equatable {
        let user: String
        let assistant: String   // may contain a <think>...</think> prefix
    }

    struct State: Codable, Equatable {
        var moodDesc: String
        var bodyDesc: String
        var todayFocus: String
        var lastDream: String
    }

    struct SourceHashes: Codable, Equatable {
        var factCardSha256: String
        var coreCardSha256: String
        var examplesSha256: String
    }

    var packVersion: Int
    var generatedAt: String          // ISO-8601, Asia/Shanghai
    var factCardVersion: String      // e.g. "v6.4"
    var coreCardVersion: String      // e.g. "v6.8"
    var examplesVersion: String      // e.g. "v8.2"
    var personaSummary: String       // trimmed MEMORY.md excerpts
    var factCard: String
    var coreCard: String
    var examples: [Example]
    var state: State
    var sourceHashes: SourceHashes
    /// SHA-256 of the canonical payload (every field above), hex.
    /// The app refuses a pack whose checksum does not match.
    var checksum: String
}
