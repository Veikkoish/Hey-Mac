import SwiftUI

/// Shopping and other lists, for the hand that isn't holding the basket.
struct ListsView: View {
    let keepsakes: Keepsakes
    @ObservedObject private var lists: Saved<KeptList>
    @EnvironmentObject private var link: PeerLink
    @Environment(\.scenePhase) private var scenePhase
    /// Ticked off lately, so a slip of the thumb can be undone.
    @State private var ticked: [String: [String]] = [:]
    @State private var lastTick = Date.distantPast
    @State private var drafts: [String: String] = [:]
    @State private var naming = false
    @State private var newName = ""
    @State private var started: [String] = []
    @FocusState private var typing: String?

    init(keepsakes: Keepsakes) {
        self.keepsakes = keepsakes
        lists = keepsakes.lists
    }

    @State private var refused: String?

    private var peerName: String? {
        #if DEBUG
        if Launch.has("store") { return "Desk" }
        #endif
        return link.peer?.name
    }

    /// Shopping is always there and always first.
    private var names: [String] {
        let others = Set(lists.items.map(\.name) + started + ticked.keys).subtracting(["shopping"])
        return ["shopping"] + others.sorted()
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { page in List {
                ForEach(names, id: \.self) { name in section(name) }
                Section {} footer: {
                    Text(peerName.map { "Shared with \($0). Say “add milk to my shopping list” there and it shows up here." }
                         ?? "Pair your desk iPhone to share these lists with it.").foregroundStyle(Color.quiet)
                }
            }
            // The row to type in stays above the keyboard.
            .onChange(of: [typing ?? "", "\(lists.items.flatMap(\.items).count)"]) {
                guard let typing else { return }
                Task { try? await Task.sleep(for: .milliseconds(400)); withAnimation { page.scrollTo("add-" + typing, anchor: .center) } }
            } }
            .navigationTitle("Lists")
            // Stays through a trip to the shop, but not until the next one.
            .onAppear(perform: tidy)
            .onChange(of: scenePhase) { if scenePhase == .active { tidy() } }
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("New list") { newName = ""; naming = true } }
            }
            .alert(refused ?? "", isPresented: Binding { refused != nil } set: { if !$0 { refused = nil } }) {}
            .alert("New list", isPresented: $naming) {
                TextField("Name, such as packing", text: $newName)
                Button("Create") {
                    let name = String(AbilityCommand.listName(newName).prefix(40))
                    guard !newName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    if !names.contains(name) { started.append(name) }
                    typing = name
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func section(_ name: String) -> some View {
        let items = lists.items.first { $0.name == name }?.items ?? []
        let done = (ticked[name] ?? []).filter { item in !items.contains(item) }
        return Section {
            ForEach(items, id: \.self) { item in
                row(item, isDone: false) {
                    ticked[name, default: []].append(item)
                    lastTick = Date()
                    _ = keepsakes.remove([item], from: name)
                }
            }
            ForEach(done, id: \.self) { item in
                row(item, isDone: true) {
                    ticked[name]?.removeAll { $0 == item }
                    _ = keepsakes.add([item], to: name)
                }
            }
            HStack(spacing: 12) {
                Image(systemName: "plus").foregroundStyle(Color.quiet).frame(width: 26).accessibilityHidden(true)
                TextField("Add to \(name)", text: Binding { drafts[name] ?? "" } set: { drafts[name] = $0 })
                    .focused($typing, equals: name).submitLabel(.done).frame(minHeight: 44)
                    .onSubmit { add(name) }
                    .accessibilityIdentifier("add-\(name)")
            }
            .id("add-\(name)")
        } header: { Text(name.capitalizedFirst).accessibilityAddTraits(.isHeader) }
    }

    private func tidy() { if lastTick.timeIntervalSinceNow < -2 * 3600 { ticked = [:] } }

    private func add(_ name: String) {
        let text = (drafts[name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let reply = keepsakes.add(text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }, to: name)
        // Keep the words if there was no room for them.
        guard !reply.hasPrefix("That list is full"), reply != Keepsakes.unsaved else { refused = reply; return }
        drafts[name] = ""
        // Ready for the next one.
        typing = name
    }

    private func row(_ item: String, isDone: Bool, act: @escaping () -> Void) -> some View {
        Button { withAnimation { act() } } label: {
            HStack(spacing: 12) {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(isDone ? Color.brandFill : Color.quiet).frame(width: 26).accessibilityHidden(true)
                Text(item).strikethrough(isDone).foregroundStyle(isDone ? Color.quiet : Color.primary)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item).accessibilityValue(isDone ? "Done" : "Not done")
        .accessibilityHint(isDone ? "Puts it back" : "Ticks it off")
        .sensoryFeedback(.selection, trigger: isDone)
    }
}
