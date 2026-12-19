import Foundation

enum MessageRole: String, Codable {
    case mozhi   // her
    case iuL     // him
    case system  // local notices (sync results, errors); never sent to the model
}

struct ChatMessage: Identifiable, Codable, Equatable {
    let id: UUID
    let role: MessageRole
    var text: String
    let createdAt: Date
    /// Relative path inside Documents for an image she drew into the chat.
    var imagePath: String?
    /// Relative path inside Documents for a file she created
    /// (e.g. "MozhiFiles/购物清单.md"); renders as a file card.
    var filePath: String?
    /// Relative path inside Documents for a cover she sang
    /// (e.g. "Songs/歌名-莫栀翻唱.m4a"); renders as an audio card.
    var audioPath: String?
    /// True when generation stopped mid-reply (token budget
    /// hit or stream error, 0.4.1): the partial text is
    /// kept and the row offers "接着说". Optional so
    /// history lines written before 0.4.1 still decode.
    var unfinished: Bool?
    /// Brain provenance note (0.4.2): set when the
    /// server brain was selected but unreachable and
    /// this reply came from the local model instead
    /// ("服务器没连上，这句是本地回的"). Shown as a
    /// small caption under the bubble — the fallback
    /// is never silent. Optional so older history
    /// lines still decode.
    var brainNote: String?
    /// True on his message when her reply generation
    /// failed outright (engine error, usage-logic
    /// round): the row shows a retry button instead
    /// of leaving the failure as a dead system line.
    /// Cleared when the retry starts. Optional so
    /// older history lines still decode.
    var failed: Bool?
    /// Tappable option card choices (0.4.7 replica:
    /// 虚线框选项 + 选中双勾）. Optional so older
    /// history lines still decode. The server can
    /// also inline them in her text as
    /// `[[选项: A|B|C]]`; MessageRow parses that
    /// marker when this field is empty.
    var options: [String]?

    var isUnfinished: Bool { unfinished == true }
    var isFailed: Bool { failed == true }

    init(role: MessageRole, text: String, imagePath: String? = nil,
         filePath: String? = nil, audioPath: String? = nil,
         unfinished: Bool? = nil, brainNote: String? = nil,
         failed: Bool? = nil, options: [String]? = nil) {
        self.id = UUID()
        self.role = role
        self.text = text
        self.createdAt = Date()
        self.imagePath = imagePath
        self.filePath = filePath
        self.audioPath = audioPath
        self.unfinished = unfinished
        self.brainNote = brainNote
        self.failed = failed
        self.options = options
    }
}
