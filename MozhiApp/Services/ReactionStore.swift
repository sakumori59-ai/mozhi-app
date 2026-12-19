import Foundation

/// Emoji reactions on chat messages (0.4.6, Muse
/// replica: 长按出反应托盘，双方可反应，反应挂在
/// 气泡下方带小头像角标）. Stored apart from the
/// message JSONL so the 0.4.5 chat pipeline stays
/// untouched: one UserDefaults JSON map keyed by
/// message id, each side holding at most one emoji
/// (tapping the same emoji again clears it).
@MainActor
final class ReactionStore: ObservableObject {
    static let shared = ReactionStore()

    enum Reactor: String, Codable {
        case iuL
        case mozhi
    }

    struct MessageReactions: Codable, Equatable {
        var iuL: String?
        var mozhi: String?

        var isEmpty: Bool { iuL == nil && mozhi == nil }
    }

    /// The long-press tray (iuL 录屏：👍❤️😂😮😢🙏🔥 + 更多）.
    static let trayEmojis = ["👍", "❤️", "😂", "😮", "😢", "🙏", "🔥"]

    /// The wider grid behind 更多.
    static let moreEmojis = [
        "🥰", "😍", "🤔", "😴", "🥺", "😭", "😡", "🫠",
        "👏", "🎉", "💯", "✨", "🌸", "🍀", "☕", "🍰",
        "🐱", "🐶", "🦊", "🐰", "💤", "⭐", "🌙", "☀️",
    ]

    @Published private(set) var reactions: [UUID: MessageReactions] = [:]

    private static let defaultsKey = "chat.reactions.v1"

    private init() {
        load()
    }

    func reactions(for messageID: UUID) -> MessageReactions {
        reactions[messageID] ?? MessageReactions()
    }

    /// Set (or clear, when the same emoji is tapped
    /// again) one side's reaction on a message.
    func toggleReaction(_ emoji: String, by reactor: Reactor,
                        on messageID: UUID) {
        var current = reactions(for: messageID)
        switch reactor {
        case .iuL:
            current.iuL = current.iuL == emoji ? nil : emoji
        case .mozhi:
            current.mozhi = current.mozhi == emoji ? nil : emoji
        }
        store(current, for: messageID)
    }

    /// Direct set without toggling (her side, driven
    /// by her own reply text in ChatStore.deliver).
    func setReaction(_ emoji: String, by reactor: Reactor,
                     on messageID: UUID) {
        var current = reactions(for: messageID)
        switch reactor {
        case .iuL: current.iuL = emoji
        case .mozhi: current.mozhi = emoji
        }
        store(current, for: messageID)
    }

    private func store(_ value: MessageReactions, for messageID: UUID) {
        if value.isEmpty {
            reactions[messageID] = nil
        } else {
            reactions[messageID] = value
        }
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
              let decoded = try? JSONDecoder().decode(
                [String: MessageReactions].self, from: data) else { return }
        reactions = Dictionary(uniqueKeysWithValues: decoded.compactMap { key, value in
            UUID(uuidString: key).map { ($0, value) }
        })
    }

    private func save() {
        let encoded = Dictionary(uniqueKeysWithValues:
            reactions.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(encoded) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}
