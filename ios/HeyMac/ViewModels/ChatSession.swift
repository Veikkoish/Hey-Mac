import Combine
import Foundation

/// One open chat. Keeps working if the user leaves the screen, so answers aren't lost.
@MainActor
final class ChatSession: ObservableObject {
    let id: UUID
    @Published private(set) var status: String?
    @Published private(set) var partial = ""
    @Published private(set) var approval: BrainApproval?
    @Published private(set) var problem: BrainError?
    @Published private(set) var isBusy = false

    private let settings: AppSettings
    private let store: Saved<Chat>
    private let abilities: Abilities
    private var turn: BrainTurn?
    private var work: Task<Void, Never>?
    /// Evidence for follow-ups. Only text and links are saved with the chat.
    private var memory: Conversation?
    private var pendingPlace: String?

    init(id: UUID, settings: AppSettings, store: Saved<Chat>, abilities: Abilities) {
        (self.id, self.settings, self.store, self.abilities) = (id, settings, store, abilities)
    }

    var chat: Chat? { store.items.first { $0.id == id } }

    private func append(_ message: ChatMessage) {
        guard let index = store.items.firstIndex(where: { $0.id == id }) else {
            // Deleted while the answer was on its way.
            if message.author == .user {
                store.items.insert(Chat(id: id, title: Chat.title(for: message.text), messages: [message]), at: 0)
            }
            return
        }
        var chat = store.items[index]
        chat.messages.append(message)
        chat.updated = Date()
        var items = store.items
        items.remove(at: index)
        store.items = [chat] + items
    }

    func send(_ text: String) {
        let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20000))
        guard !text.isEmpty, !isBusy else { return }
        if memory == nil { memory = chat?.history ?? Chat(title: "").history }
        append(ChatMessage(author: .user, text: text))
        ask(text)
    }

    /// Asks the last unanswered question again.
    func retry() {
        guard !isBusy, let last = chat?.messages.last, last.author == .user else { return }
        if memory == nil { memory = chat?.history }
        ask(last.text)
    }

    /// Moves an older question that failed to the end and asks it.
    func askAgain(_ message: ChatMessage) {
        guard !isBusy, let index = store.items.firstIndex(where: { $0.id == id }) else { return }
        store.items[index].messages.removeAll { $0.id == message.id }
        send(message.text)
    }

    func stop() {
        turn?.cancel()
        work?.cancel()
    }

    func decide(_ allow: Bool) {
        guard let request = approval else { return }
        approval = nil
        turn?.decide(request.id, allow)
    }

    private func ask(_ text: String) {
        problem = nil
        isBusy = true
        partial = ""
        status = "Thinking…"
        work = Task {
            await answer(text)
            isBusy = false
            status = nil
            partial = ""
            approval = nil
            turn = nil
        }
    }

    private func finish(_ question: String, _ text: String, _ result: Research?, links: [DeskItem.Link] = [], staysHere: Bool = false) {
        memory?.record(question, reply: staysHere ? ChatMessage.kept : text, result: result)
        append(ChatMessage(author: .assistant, text: text, links: result?.links.map { .init(title: $0.title, url: $0.url) } ?? links, staysHere: staysHere ? true : nil))
    }

    private func answer(_ text: String) async {
        // Also while it waits for a town. No town sounds like a command.
        if let command = AbilityCommand(text) {
            pendingPlace = nil
            let gate = Gate()
            turn = BrainTurn(events: AsyncThrowingStream { $0.finish() }, cancel: { Task { await gate.close() } },
                             decide: { id, allow in Task { await gate.open(id, allow) } })
            let reply = await abilities.perform(command) { [weak self] request in
                self?.approval = request
                self?.status = "Waiting for you"
                return await gate.wait(request.id)
            }
            if !Task.isCancelled { finish(text, reply, nil, staysHere: command.readsAgenda) }
            return
        }
        let request = AnswerMode.parse(text)
        var question = request.question
        if let base = pendingPlace, PlaceQuery(question) == nil, question.count <= 80, !question.contains("?") {
            question = base + " in " + question.replacingOccurrences(of: #"(?i)^(in|near) "#, with: "", options: .regularExpression)
        }
        pendingPlace = nil
        let brain = Result { () throws(BrainError) in try settings.makeBrain() }
        var isPlace = false
        if let place = PlaceQuery(question) {
            guard let resolved = place.resolved(desk: nil, current: nil) else {
                pendingPlace = place.base
                finish(text, "Which town or neighborhood should I search?", nil)
                return
            }
            isPlace = true
            question = resolved
            if (try? brain.get())?.canSearch != true { await lookUp(text, resolved); return }
        }
        do {
            let turn = try brain.get().respond(to: BrainRequest(text: question, history: memory ?? Conversation(), style: .chat,
                                                                mode: request.mode, placeRequest: isPlace, abilities: abilities))
            self.turn = turn
            var links: [DeskItem.Link] = []
            for try await event in turn.events {
                switch event {
                case .status(let new):
                    partial = ""
                    status = switch new { case .thinking: "Thinking…"; case .searching: "Searching the web…"; case .working(let what): what + "…" }
                case .text(let piece):
                    status = nil
                    partial += piece
                case .link(let title, let url): links.append(.init(title: title, url: url))
                case .approval(let ask): approval = ask; status = "Waiting for you"
                case .done(let reply):
                    finish(text, reply.text, reply.result, links: links)
                    return
                }
            }
            throw CancellationError()
        } catch let error as BrainError {
            problem = error
        } catch {
            // Stopped by the user. Keep what they already read.
            let shown = partial.trimmingCharacters(in: .whitespacesAndNewlines)
            if !shown.isEmpty { finish(text, shown + " …", nil) }
        }
    }

    private func lookUp(_ text: String, _ query: String) async {
        status = "Searching Apple Maps…"
        do {
            #if DEBUG
            let found = Launch.has("brain") ? Self.sample : try await PlaceLookup.search(query)
            #else
            let found = try await PlaceLookup.search(query)
            #endif
            guard !Task.isCancelled else { return }
            guard let found else { finish(text, "Apple Maps found no matching addresses. Try a different area.", nil); return }
            finish(text, "Apple Maps found:\n" + found.branches.map { "**\($0.name)**, \($0.address)" }.joined(separator: "\n")
                   + "\nCheck opening hours before you go.", .places(found))
        } catch {
            if !Task.isCancelled { finish(text, "I couldn't reach Apple Maps. Try again later.", nil) }
        }
    }

    #if DEBUG
    private static var sample: Places? {
        guard let page = SearchPage(["url": "https://maps.apple.com/?q=test", "title": "Kahvila Testi", "content": "Testikatu 2, Helsinki"]) else { return nil }
        return Places(branches: [.init(name: "Kahvila Testi", address: "Testikatu 2, Helsinki", hours: nil, distance: nil, source: page, directions: page.url)])
    }
    #endif
}

/// Keeps sessions alive while their answers are being written.
@MainActor
final class ChatSessions: ObservableObject {
    private var open: [UUID: ChatSession] = [:]
    func session(_ id: UUID, _ app: AppModel) -> ChatSession {
        if let session = open[id] { return session }
        let session = ChatSession(id: id, settings: app.settings, store: app.chats, abilities: app.abilities)
        open[id] = session
        return session
    }
    func close(_ id: UUID) { open.removeValue(forKey: id)?.stop() }
}
