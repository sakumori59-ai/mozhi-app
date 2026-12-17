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

    var isUnfinished: Bool { unfinished == true }

    init(role: MessageRole, text: String, imagePath: String? = nil,
         filePath: String? = nil, audioPath: String? = nil,
         unfinished: Bool? = nil) {
        self.id = UUID()
        self.role = role
        self.text = text
        self.createdAt = Date()
        self.imagePath = imagePath
        self.filePath = filePath
        self.audioPath = audioPath
        self.unfinished = unfinished
    }
}
