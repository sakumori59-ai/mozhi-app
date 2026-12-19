import Foundation

/// One conversation thread (0.4.2, Muse-app-aligned
/// structure and usage logic): the list shows threads
/// pinned-first then by most recent activity, each row
/// carrying the last message's preview and an unread
/// badge; each thread's messages persist as their own
/// JSONL file under Documents/conversations/.
struct Conversation: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    let createdAt: Date
    var updatedAt: Date
    /// Last message snippet for the list row
    /// (usage-logic round). Optional so indexes
    /// written before this round still decode.
    var lastPreview: String?
    /// Her messages that arrived while this thread
    /// was not open (proactive greetings, a reply
    /// finishing after iuL switched away). Opening
    /// the thread clears it.
    var unreadCount: Int?
    /// Pinned threads sort above the rest.
    var pinned: Bool?
    /// True once iuL renamed the thread by hand;
    /// the automatic first-message title then
    /// never overwrites it.
    var titleIsCustom: Bool?
    /// Archived threads leave the main list and
    /// sit in the side menu's 已归档 row (0.4.6,
    /// Muse ••• menu). Optional so older indexes
    /// still decode.
    var archived: Bool?

    var unread: Int { unreadCount ?? 0 }
    var isPinned: Bool { pinned == true }
    var isArchived: Bool { archived == true }

    init(title: String = "和莫栀") {
        self.id = UUID()
        self.title = title
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    /// Automatic thread title from his first message
    /// (usage-logic round): the first sentence,
    /// capped at 16 characters; punctuation-only or
    /// empty input keeps the default. Mirrored in
    /// the push package's mirror tests.
    static func generatedTitle(fromFirstUserText text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "和莫栀" }
        let sentenceEnders: Set<Character> = ["。", "！", "？", "!", "?", "\n"]
        var sentence = ""
        for ch in trimmed {
            if sentenceEnders.contains(ch) { break }
            sentence.append(ch)
        }
        let base = sentence.isEmpty ? trimmed : sentence
        let cleaned = base.trimmingCharacters(
            in: CharacterSet(charactersIn: "，。、；：·…—- \t"))
        guard !cleaned.isEmpty else { return "和莫栀" }
        return String(cleaned.prefix(16))
    }

    /// List-row preview for one message: plain text
    /// truncated, media named instead of dumped.
    static func previewText(for message: ChatMessage) -> String {
        if message.imagePath != nil {
            return message.role == .iuL ? "[图片]" : "[图片] \(message.text)"
        }
        if let filePath = message.filePath {
            return "[文件] \((filePath as NSString).lastPathComponent)"
        }
        if message.audioPath != nil {
            return "[语音] \(message.text)"
        }
        let oneLine = message.text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return String(oneLine.prefix(40))
    }
}
