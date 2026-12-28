import Foundation

/// A list the user keeps with Hey Mac. The same on both paired phones.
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
    /// What happened to each thing, so that two phones can agree later.
    private let changes: Saved<ListChange>
    /// Tells the other phone.
    var changed: ([ListChange]) -> Void = { _ in }

    init(folder: URL?) {
        lists = Saved("lists", folder: folder)
        memories = Saved("memories", folder: folder)
        changes = Saved("list-changes", folder: folder)
    }

    /// What changed since this was last cleared, to take it back.
    struct Edit { var date = Date(); var list: String?; var on: [(String, String)] = [], off: [(String, String)] = [], learned: [UUID] = [], forgot: [Memory] = [] }
    var edit: Edit?

    func undo(_ edit: Edit) {
        var new = lists.items
        for (name, item) in edit.on { if let i = new.firstIndex(where: { Self.same($0.name, name) }) { new[i].items.removeAll { Self.same($0, item) } } }
        for (name, item) in edit.off {
            if let i = new.firstIndex(where: { Self.same($0.name, name) }) {
                if !new[i].items.contains(where: { Self.same($0, item) }) { new[i].items.append(item) }
            } else { new.append(KeptList(name: name, items: [item])) }
        }
        store(new)
        memories.items = memories.items.filter { !edit.learned.contains($0.id) } + edit.forgot
        self.edit = nil
    }

    /// Deletes everything on this iPhone and tells nobody.
    func clear() { lists.erase(); memories.erase(); changes.erase(); edit = nil }

    /// The user empties it all. Shared lists go on both phones, or they would come back.
    func forgetEverything() {
        memories.erase()
        store([])
        edit = nil // Gone means gone.
    }

    // MARK: - Lists on two phones

    /// Every change made here goes through this.
    private func store(_ new: [KeptList]) {
        let old = lists.items, kept = new.filter { !$0.items.isEmpty }
        lists.items = kept
        func all(_ lists: [KeptList]) -> [(String, String)] { lists.flatMap { list in list.items.map { (list.name, $0) } } }
        let before = Set(all(old).map { ListChange.key($0.0, $0.1) }), after = Set(all(kept).map { ListChange.key($0.0, $0.1) })
        let on = all(kept).filter { !before.contains(ListChange.key($0.0, $0.1)) }, off = all(old).filter { !after.contains(ListChange.key($0.0, $0.1)) }
        let made = on.map { change($0.0, $0.1, true) } + off.map { change($0.0, $0.1, false) }
        guard !made.isEmpty else { return }
        var edit = edit ?? Edit()
        edit.list = made.last?.list
        edit.on += on
        edit.off += off
        self.edit = edit
        note(made)
        changed(made)
    }

    /// Later than anything known about it, even if the other phone's clock is ahead.
    private func change(_ list: String, _ item: String, _ isOn: Bool) -> ListChange {
        let last = changes.items.first { $0.id == ListChange.key(list, item) }?.date ?? .distantPast
        return ListChange(list: list, item: item, isOn: isOn, date: max(Date(), last.addingTimeInterval(0.001)))
    }

    private func note(_ made: [ListChange]) {
        // Longer than a pairing lasts, or an old phone would bring things back.
        let ids = Set(made.map(\.id)), longAgo = Date().addingTimeInterval(-120 * 86400)
        changes.items = changes.items.filter { !ids.contains($0.id) && ($0.isOn || $0.date > longAgo) } + made
    }

    /// Everything the other phone needs to catch up.
    var snapshot: [ListChange] {
        let known = Set(changes.items.map(\.id))
        // Kept before phones shared lists, so any real change beats it.
        let older = lists.items.flatMap { list in list.items.map { ListChange(list: list.name, item: $0, isOn: true, date: Date(timeIntervalSince1970: 0)) } }
        return changes.items + older.filter { !known.contains($0.id) }
    }

    /// Changes from the other phone. False if they couldn't be saved.
    func merge(_ theirs: [ListChange]) -> Bool {
        var known = Dictionary(changes.items.map { ($0.id, $0) }) { $1 }, new = lists.items, news: [String: ListChange] = [:]
        for raw in theirs.prefix(500) {
            let name = String(AbilityCommand.listName(raw.list).prefix(40)), item = String(raw.item.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
            guard !item.isEmpty else { continue }
            // Dated as they come. A change made here is always later than what it changes.
            let one = ListChange(list: name, item: item, isOn: raw.isOn, date: min(raw.date, .distantFuture))
            if let mine = known[one.id], mine.date > one.date || (mine.date == one.date && (mine.isOn == one.isOn || !mine.isOn)) { continue }
            let index = new.firstIndex { Self.same($0.name, name) }
            if one.isOn {
                if let index {
                    if !new[index].items.contains(where: { Self.same($0, item) }) {
                        guard new[index].items.count < 200 else { continue }
                        new[index].items.append(item)
                    }
                } else {
                    guard new.count < 40 else { continue }
                    new.append(KeptList(name: name, items: [item]))
                }
            } else if let index { new[index].items.removeAll { Self.same($0, item) } }
            known[one.id] = one
            news[one.id] = one
        }
        lists.items = new.filter { !$0.items.isEmpty }
        if !news.isEmpty { note(Array(news.values)) } else if !changes.isSaved { changes.save() }
        if !lists.isSaved { lists.save() }
        return lists.isSaved && changes.isSaved
    }

    private static let unsaved = "I couldn't save that. This iPhone may be full."

    private static func same(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    static func spoken(_ items: [String]) -> String { items.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))) }

    func add(_ items: [String], to name: String) -> String {
        // “Milk, milk” is one thing to buy.
        var clean: [String] = []
        for item in items.map({ String($0.prefix(120)) }) where !clean.contains(where: { Self.same($0, item) }) { clean.append(item) }
        var list = lists.items.first { Self.same($0.name, name) } ?? KeptList(name: name, items: [])
        let new = clean.filter { item in !list.items.contains { Self.same($0, item) } }
        guard list.items.count + new.count <= 200, lists.items.count < 40 || lists.items.contains(where: { $0.id == list.id }) else { return "That list is full. Clear it first." }
        guard !new.isEmpty else { return "\(Self.spoken(clean).capitalizedFirst) \(clean.count == 1 ? "is" : "are") already on your \(name) list." }
        list.items += new
        store(lists.items.filter { $0.id != list.id } + [list])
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
            if found.count > 1, !found.allSatisfy({ Self.same($0, found[0]) }) { return "Which one: \(found.prefix(4).formatted(.list(type: .or).locale(Locale(identifier: "en_US"))))?" }
            if !found.isEmpty { gone += found } else { missing.append(item) }
        }
        var new = lists.items
        new[index].items.removeAll { gone.contains($0) }
        store(new)
        guard !gone.isEmpty else { return "I don't see \(Self.spoken(missing)) on your \(name) list." }
        return "\(Self.spoken(gone).capitalizedFirst) \(gone.count == 1 ? "is" : "are") off your \(name) list." + (missing.isEmpty ? "" : " I didn't see \(Self.spoken(missing)).")
    }

    func empty(_ name: String) -> String {
        guard let list = lists.items.first(where: { Self.same($0.name, name) }), !list.items.isEmpty else { return "Your \(name) list is already empty." }
        store(lists.items.filter { $0.id != list.id })
        return "Cleared \(list.items.count) \(list.items.count == 1 ? "thing" : "things") from your \(name) list."
    }

    func remember(_ fact: String) -> String {
        let text = String(fact.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard !text.isEmpty else { return "Remember what?" }
        guard !memories.items.contains(where: { Self.same($0.text, text) }) else { return "I already had that one." }
        guard memories.items.count < 100 else { return "My memory is full. Delete something in Settings first." }
        let memory = Memory(text: text)
        memories.items.append(memory)
        edit = Edit(learned: [memory.id])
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
        guard let match = recalled(words) else { return "I had nothing like that." }
        memories.items.removeAll { $0.id == match.id }
        edit = Edit(forgot: [match])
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
