import Foundation

/// A list the user keeps with Hey Mac. Stays on this iPhone.
nonisolated struct KeptList: Codable, Identifiable, Equatable, Sendable {
    var id: String { name }
    let name: String
    var items: [String]
}

/// Something the user asked Hey Mac to remember.
nonisolated struct Memory: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    let text: String
    var date = Date()
}

/// Lists and memories, with the sentences that confirm each change.
@MainActor
final class Keepsakes {
    let lists: Saved<KeptList>
    let memories: Saved<Memory>

    init(folder: URL?) {
        lists = Saved("lists", folder: folder)
        memories = Saved("memories", folder: folder)
    }

    func clear() { lists.erase(); memories.erase() }
    private static let unsaved = "I couldn't save that. This iPhone may be full."

    private static func same(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    static func spoken(_ items: [String]) -> String { items.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))) }

    func add(_ items: [String], to name: String) -> String {
        let clean = items.map { String($0.prefix(120)) }
        var list = lists.items.first { Self.same($0.name, name) } ?? KeptList(name: name, items: [])
        let new = clean.filter { item in !list.items.contains { Self.same($0, item) } }
        guard list.items.count + new.count <= 200, lists.items.count < 40 || lists.items.contains(where: { $0.id == list.id }) else { return "That list is full. Clear it first." }
        guard !new.isEmpty else { return "\(Self.spoken(clean).capitalizedFirst) \(clean.count == 1 ? "is" : "are") already on your \(name) list." }
        list.items += new
        lists.items = lists.items.filter { $0.id != list.id } + [list]
        guard lists.isSaved else { return Self.unsaved }
        return "Added \(Self.spoken(new)) to your \(name) list."
    }

    func read(_ name: String) -> String {
        guard let list = lists.items.first(where: { Self.same($0.name, name) }), !list.items.isEmpty else { return "Your \(name) list is empty." }
        return "On your \(name) list: \(Self.spoken(list.items))."
    }

    func remove(_ wanted: [String], from name: String) -> String {
        guard let index = lists.items.firstIndex(where: { Self.same($0.name, name) }) else { return "Your \(name) list is empty." }
        var gone: [String] = [], missing: [String] = []
        for item in wanted {
            let items = lists.items[index].items, words = Set(Self.words(item))
            // “Bread” finds rye bread. “Oil” doesn't find toilet paper.
            let found = items.filter { Self.same($0, item) }.nonEmpty ?? items.filter { !words.isEmpty && words.isSubset(of: Self.words($0)) }
            if found.count > 1 { return "Which one: \(found.prefix(4).formatted(.list(type: .or).locale(Locale(identifier: "en_US"))))?" }
            if let one = found.first { gone.append(one) } else { missing.append(item) }
        }
        lists.items[index].items.removeAll { gone.contains($0) }
        guard !gone.isEmpty else { return "I don't see \(Self.spoken(missing)) on your \(name) list." }
        return "\(Self.spoken(gone).capitalizedFirst) \(gone.count == 1 ? "is" : "are") off your \(name) list." + (missing.isEmpty ? "" : " I didn't see \(Self.spoken(missing)).")
    }

    func empty(_ name: String) -> String {
        guard let list = lists.items.first(where: { Self.same($0.name, name) }), !list.items.isEmpty else { return "Your \(name) list is already empty." }
        lists.items.removeAll { $0.id == list.id }
        return "Cleared \(list.items.count) \(list.items.count == 1 ? "thing" : "things") from your \(name) list."
    }

    func remember(_ fact: String) -> String {
        let text = String(fact.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard !text.isEmpty else { return "Remember what?" }
        guard !memories.items.contains(where: { Self.same($0.text, text) }) else { return "I already had that one." }
        guard memories.items.count < 100 else { return "My memory is full. Delete something in Settings first." }
        memories.items.append(Memory(text: text))
        guard memories.isSaved else { return Self.unsaved }
        return "Got it. I'll remember that \(Self.toYou(text))."
    }

    func recall() -> String {
        guard !memories.items.isEmpty else { return "Nothing yet. Say “remember that I'm allergic to nuts.”" }
        let recent = memories.items.suffix(5).map { Self.toYou($0.text) }
        return "I remember that \(Self.spoken(recent))." + (memories.items.count > 5 ? " The rest is in Settings." : "")
    }

    func forget(_ words: String) -> String {
        if ["everything", "everything you know", "everything about me"].contains(words.lowercased()) {
            return "That one takes a tap. Open Settings, then Memory and lists."
        }
        let wanted = Set(Self.words(words))
        guard let match = recalled(words) else { return "I had nothing like that." }
        memories.items.removeAll { $0.id == match.id }
        return "Forgotten: \(Self.toYou(match.text))."
    }

    /// The memory the user most likely means. Ask before deleting it.
    func recalled(_ words: String) -> Memory? {
        let wanted = Set(Self.words(words))
        return memories.items.map { ($0, Self.overlap($0, wanted)) }.max { $0.1 < $1.1 }.flatMap { $0.1 >= max(1, (wanted.count + 1) / 2) ? $0.0 : nil }
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !["that", "i", "m", "my", "the", "a", "is", "am", "s", "about", "to", "you"].contains($0) }
    }
    private static func overlap(_ memory: Memory, _ wanted: Set<String>) -> Int { wanted.intersection(words(memory.text)).count }

    /// “I'm allergic to nuts” → “you're allergic to nuts”.
    static func toYou(_ text: String) -> String {
        var out = text
        for (from, to) in [("I'm", "you're"), ("I am", "you are"), ("I've", "you've"), ("I was", "you were"), ("I", "you"), ("my", "your"), ("mine", "yours"), ("me", "you")] {
            out = out.replacingOccurrences(of: "(?i)(?<![\\w'])\(from)(?![\\w'])", with: to, options: .regularExpression)
        }
        return out
    }
}

nonisolated extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

nonisolated extension Array {
    var nonEmpty: Self? { isEmpty ? nil : self }
}
