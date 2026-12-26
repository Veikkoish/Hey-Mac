import Combine
import Foundation

nonisolated struct ChatMessage: Codable, Identifiable, Equatable, Sendable {
    enum Author: String, Codable { case user, assistant }
    var id = UUID()
    let author: Author
    var text: String
    var links: [DeskItem.Link] = []
    var date = Date()
    /// Read from this iPhone's calendar or reminders. Shown here, never sent along with later questions.
    var staysHere: Bool?
    var forHistory: String { staysHere == true ? Self.kept : text }
    static let kept = "(Answered on this iPhone.)"
}

nonisolated struct Chat: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var title: String
    var messages: [ChatMessage] = []
    var updated = Date()

    static func title(for text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        let short = line.prefix(48)
        guard short.count < line.count else { return line }
        return (short.lastIndex(of: " ").map { short[..<$0] } ?? short) + "…"
    }

    /// Recent turns for the model. Long chats are cut from the start.
    var history: Conversation {
        var conversation = Conversation(turns: 20, questionLimit: 8000, replyLimit: 8000)
        var question: String?
        for message in messages {
            switch message.author {
            case .user: question = message.text
            case .assistant:
                if let asked = question { conversation.record(asked, reply: message.forHistory, result: nil) }
                question = nil
            }
        }
        return conversation
    }
}

/// A list saved as one JSON file on this phone.
@MainActor
final class Saved<Item: Codable & Identifiable & Equatable>: ObservableObject {
    @Published var items: [Item] { didSet { if items != oldValue { save() } } }
    private let file: URL?
    /// False after a write failed, for example on a full disk.
    private(set) var isSaved = true

    init(_ name: String, folder: URL?) {
        file = folder?.appending(path: name + ".json")
        items = []
        guard let file, let data = try? Data(contentsOf: file) else { return }
        if let saved = try? JSONDecoder().decode([Item].self, from: data) { items = saved } else {
            // Keep what can't be read instead of overwriting it with the next save.
            try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("damaged"))
        }
    }

    /// Leaves nothing behind, not even a copy that couldn't be read.
    func erase() {
        items = []
        save()
    }

    func save() {
        isSaved = true
        guard let file else { return }
        guard !items.isEmpty else {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: file.appendingPathExtension("damaged"))
            return
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        let options: Data.WritingOptions = .atomic
        #endif
        do { try JSONEncoder().encode(items).write(to: file, options: options) } catch { isSaved = false }
    }
}

nonisolated struct InboxItem: Codable, Identifiable, Equatable, Sendable {
    let item: DeskItem
    var isRead = false
    var id: UUID { item.id }
}
