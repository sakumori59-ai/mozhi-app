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

    init(role: MessageRole, text: String, imagePath: String? = nil,
         filePath: String? = nil, audioPath: String? = nil) {
        self.id = UUID()
        self.role = role
        self.text = text
        self.createdAt = Date()
        self.imagePath = imagePath
        self.filePath = filePath
        self.audioPath = audioPath
    }
}
