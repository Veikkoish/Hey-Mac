import Combine
import SwiftUI

struct CompanionView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        TabView(selection: $app.tab) {
            Tab("Chats", systemImage: "bubble.left.and.bubble.right", value: AppModel.Tab.chats) { ChatsView(store: app.chats) }
            Tab("From desk", systemImage: "tray", value: AppModel.Tab.inbox) { InboxView(store: app.inbox) }
                .badge(app.inbox.items.filter { !$0.isRead }.count)
            Tab("Lists", systemImage: "checklist", value: AppModel.Tab.lists) { ListsView(keepsakes: app.keepsakes) }
            Tab("Settings", systemImage: "gearshape", value: AppModel.Tab.settings) { CompanionSettings() }
                .badge(AppExpiry.isSoon(AppExpiry.date) ? Text("!") : nil)
        }
        .onReceive(app.inbox.objectWillChange) { app.objectWillChange.send() }
    }
}

struct ChatsView: View {
    @ObservedObject var store: Saved<Chat>
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var sessions = ChatSessions()
    @State private var path: [UUID] = []
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var search = ""
    @State private var draft = ""

    private var shown: [Chat] {
        search.isEmpty ? store.items : store.items.filter { chat in
            chat.title.localizedCaseInsensitiveContains(search) || chat.messages.contains { $0.text.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.items.isEmpty { empty } else { list }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Chats")
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Composer(text: $draft, prompt: store.items.isEmpty ? "Ask anything" : "New chat", isBusy: false, stop: {}) {
                    let id = UUID()
                    sessions.session(id, app).send(draft)
                    draft = ""
                    path = [id]
                }
            }
            .navigationDestination(for: UUID.self) { id in
                ChatView(session: sessions.session(id, app), store: store) { path = []; delete(id) }
            }
        }
    }

    private var empty: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text("What do you need?").font(.title2.bold()).padding(.top, 48)
                Text("Ask anything, or start with one of these.").foregroundStyle(Color.quiet).padding(.bottom, 8)
                ForEach(["Find cafés in Helsinki"] + (settings.claudeReady ? ["What can I cook with eggs and spinach?", "Write a polite reply to my landlord"] : ["What's the weather in Helsinki?", "Add milk to my shopping list"]), id: \.self) { idea in
                    Button { draft = idea } label: {
                        Text(idea).multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).padding(.horizontal, 16)
                            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private var list: some View {
        List {
            ForEach(shown) { chat in
                NavigationLink(value: chat.id) {
                    VStack(alignment: .leading, spacing: 3) {
                        let large = textSize.isAccessibilitySize
                        (large ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))) {
                            Text(chat.title).font(.headline).lineLimit(large ? 3 : 1)
                            if !large { Spacer() }
                            Text(chat.updated.short).font(.subheadline).foregroundStyle(Color.quiet)
                        }
                        Text(chat.messages.last?.text.replacingOccurrences(of: "**", with: "") ?? "").font(.subheadline).foregroundStyle(Color.quiet).lineLimit(2)
                    }
                    .accessibilityElement(children: .combine)
                }
                .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { delete(chat.id) } }
            }
            if shown.isEmpty { ContentUnavailableView.search(text: search).listRowBackground(Color.clear) }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search chats")
    }

    private func delete(_ id: UUID) {
        sessions.close(id)
        store.items.removeAll { $0.id == id }
    }
}

extension Date {
    var short: String {
        Calendar.current.isDateInToday(self) ? formatted(date: .omitted, time: .shortened)
            : timeIntervalSinceNow > -6 * 86400 ? formatted(.dateTime.weekday(.abbreviated)) : formatted(.dateTime.day().month(.abbreviated))
    }
}

struct Composer: View {
    @Binding var text: String
    let prompt: String
    let isBusy: Bool
    let stop: () -> Void
    let send: () -> Void
    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField(prompt, text: $text, axis: .vertical).lineLimit(1...6)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(Color(.systemBackground), in: .rect(cornerRadius: 22))
                .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Color(.separator)) }
                .accessibilityIdentifier("composer")
            Button(action: isBusy ? stop : send) {
                Image(systemName: isBusy ? "stop.fill" : "arrow.up").font(.headline).foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(Color.brandFill.opacity(isBusy || !isEmpty ? 1 : 0.4), in: .circle)
            }
            .disabled(!isBusy && isEmpty).accessibilityLabel(isBusy ? "Stop" : "Send").accessibilityIdentifier("send")
        }
        .padding(.horizontal, 14).padding(.vertical, 8).background(.bar)
    }
}

struct ChatView: View {
    @ObservedObject var session: ChatSession
    @ObservedObject var store: Saved<Chat>
    let delete: () -> Void
    @EnvironmentObject private var settings: AppSettings
    @State private var draft = ""
    @State private var renaming = false
    @State private var title = ""
    @State private var confirming = false
    @State private var fixingKey = false

    var body: some View {
        let chat = store.items.first { $0.id == session.id }
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    let messages = chat?.messages ?? []
                    ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                        Bubble(message: message)
                        // The last one shows its problem below instead.
                        if message.author == .user, index + 1 < messages.count, messages[index + 1].author == .user {
                            Button("Not answered · Ask again") { session.askAgain(message) }
                                .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
                                .disabled(session.isBusy)
                        }
                    }
                    if !session.isBusy, session.problem == nil, messages.last?.author == .user {
                        Button("Not answered · Ask again") { session.retry() }
                            .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
                    }
                    if !session.partial.isEmpty { Markdown(text: session.partial).accessibilityIdentifier("partial") }
                    if let status = session.status {
                        HStack(spacing: 10) { ProgressView(); Text(status).foregroundStyle(Color.quiet) }.accessibilityElement(children: .combine)
                    }
                    if let request = session.approval { approval(request) }
                    if let problem = session.problem { card(problem) }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: chat?.messages.count) { withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: session.partial) { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: session.problem) { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: session.approval) { proxy.scrollTo("end", anchor: .bottom) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Composer(text: $draft, prompt: "Ask anything", isBusy: session.isBusy, stop: session.stop) { session.send(draft); draft = "" }
        }
        .navigationTitle(chat?.title ?? "Chat").navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            Menu {
                Button("Rename", systemImage: "pencil") { title = chat?.title ?? ""; renaming = true }
                Button("Delete chat", systemImage: "trash", role: .destructive) { confirming = true }
            } label: { Label("Chat options", systemImage: "ellipsis.circle") }
        }
        .alert("Rename chat", isPresented: $renaming) {
            TextField("Name", text: $title)
            Button("Save") {
                let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty, let index = store.items.firstIndex(where: { $0.id == session.id }) { store.items[index].title = String(name.prefix(80)) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete this chat?", isPresented: $confirming) {
            Button("Delete", role: .destructive, action: delete)
            Button("Cancel", role: .cancel) {}
        } message: { Text("This can't be undone.") }
        .sheet(isPresented: $fixingKey) {
            NavigationStack { ClaudePage().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { fixingKey = false; if settings.claudeReady { session.retry() } } } } }
        }
        .onChange(of: session.isBusy) { _, busy in
            if !busy, let reply = session.chat?.messages.last, reply.author == .assistant {
                AccessibilityNotification.Announcement(reply.text).post()
            }
        }
    }

    private func approval(_ request: BrainApproval) -> some View {
        Card(tint: Color.brand.opacity(0.12)) {
            Text(request.title).font(.headline)
            if !request.detail.isEmpty { Text(request.detail) }
            HStack(spacing: 12) {
                Button(request.no) { session.decide(false) }.buttonStyle(QuietButton()).accessibilityIdentifier("decline")
                Button(request.yes) { session.decide(true) }.buttonStyle(MainButton()).accessibilityIdentifier("allow-once")
            }
        }
    }

    private func card(_ problem: BrainError) -> some View {
        let setUp = problem == .notSetUp || problem == .noConsent, hasKey = settings.services.contains(.claude)
        return Card(tint: setUp ? Color.brand.opacity(0.12) : Color.red.opacity(0.12)) {
            Text(setUp ? (hasKey ? "Turn on Claude to answer this" : "Connect Claude to answer this") : problem == .offline ? "You're offline" : problem.message).font(.headline).accessibilityIdentifier("problem")
            if setUp { Text(hasKey ? "Sending questions to Claude is turned off." : "Places, weather, lists and reminders work without it. Everything else needs your own API key.") }
            if problem == .offline { Text("Your question is saved.") }
            switch problem.fix {
            case .setUp: Button(hasKey ? "Turn on Claude" : "Connect Claude") { fixingKey = true }.buttonStyle(MainButton())
            case .updateKey: Button("Update key") { fixingKey = true }.font(.headline).frame(minHeight: 44)
            case .addCredit:
                HStack(spacing: 24) {
                    Link("Add credit", destination: URL(string: "https://platform.claude.com/settings/billing")!)
                    Button("Try again") { session.retry() }
                }
                .font(.headline).frame(minHeight: 44)
            case .retry: Button("Try again") { session.retry() }.font(.headline).frame(minHeight: 44)
            }
        }
    }
}

private struct Bubble: View {
    let message: ChatMessage
    var body: some View {
        if message.author == .user {
            Text(message.text).textSelection(.enabled).foregroundStyle(.white).padding(.horizontal, 15).padding(.vertical, 10)
                .background(Color.brandFill, in: .rect(cornerRadius: 20)).frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 48)
                .accessibilityLabel("You: \(message.text)")
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Markdown(text: message.text)
                Links(links: message.links)
            }
        }
    }
}

/// Inline Markdown, keeping the reply's own line breaks.
struct Markdown: View {
    let text: String
    var body: some View {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        Text((try? AttributedString(markdown: text, options: options)) ?? AttributedString(text))
            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Links: View {
    let links: [DeskItem.Link]
    var body: some View {
        ForEach(links.filter { $0.url.scheme == "https" }, id: \.self) { link in
            Link(destination: link.url) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(link.title).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                        Text(link.url.host ?? "").font(.subheadline).foregroundStyle(Color.quiet)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.subheadline)
                }
                .padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 44)
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color(.separator)) }.contentShape(.rect)
            }
        }
    }
}
