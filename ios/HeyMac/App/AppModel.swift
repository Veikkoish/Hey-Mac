import Combine
import SwiftUI
import UserNotifications

/// Owns what both roles share.
@MainActor
final class AppModel: ObservableObject {
    enum Tab { case chats, inbox, lists, settings }

    let settings: AppSettings
    let link: PeerLink
    let chats: Saved<Chat>
    let inbox: Saved<InboxItem>
    let keepsakes: Keepsakes
    let abilities: Abilities

    @Published var tab = Tab.chats
    /// A code that arrived as a link. Nothing connects before the user agrees.
    @Published var offer: PairingOffer?
    @Published var wrongRoleLink = false
    @Published var badLink = false
    @Published var pushFailed = false
    /// When the desk app stops opening. The desk says so itself.
    @Published private(set) var deskExpires: Date? { didSet { settings.defaults.set(deskExpires, forKey: "deskExpires") } }
    @Published private(set) var notifications = UNAuthorizationStatus.notDetermined
    /// What the companion answered about sharing its Claude key.
    enum KeyAnswer { case waiting, received, missing, declined }
    @Published var keyAnswer: KeyAnswer?

    init() {
        #if DEBUG
        if Launch.scenario != nil {
            let defaults = UserDefaults(suiteName: "uitest")!
            defaults.removePersistentDomain(forName: "uitest")
            settings = AppSettings(vault: MemoryVault(), defaults: defaults)
            settings.role = .desk
            settings.isSetUp = true
            link = PeerLink(vault: settings.vault, name: settings.deskName)
            chats = Saved("chats", folder: nil)
            inbox = Saved("inbox", folder: nil)
            keepsakes = Keepsakes(folder: nil)
            abilities = Abilities(keepsakes: keepsakes, agenda: SampleAgenda())
            return
        }
        #endif
        settings = AppSettings(vault: KeychainVault(), defaults: .standard)
        // The Keychain outlives a deleted app. Don't bring old keys back unasked.
        if !settings.defaults.bool(forKey: "installed") {
            for name in AppSettings.Service.allCases.map(\.rawValue) + ["peer", "farewells"] { settings.setSecretGone(name) }
            settings.defaults.set(true, forKey: "installed")
        }
        #if DEBUG
        // Before the link loads them.
        if Launch.has("fresh") { for name in ["peer", "farewells"] { settings.vault.write(name, nil) } }
        #endif
        let folder = URL.applicationSupportDirectory
        chats = Saved("chats", folder: folder)
        inbox = Saved("inbox", folder: folder)
        keepsakes = Keepsakes(folder: folder)
        var agenda: any Agenda = SystemAgenda()
        #if DEBUG
        if Launch.has("brain") { agenda = SampleAgenda() }
        #endif
        abilities = Abilities(keepsakes: keepsakes, agenda: agenda)
        abilities.isDesk = { [settings] in settings.role == .desk }
        abilities.area = { [settings] in settings.deskArea }
        #if DEBUG
        if Launch.has("brain") { abilities.weather = .sample }
        #endif
        link = PeerLink(vault: settings.vault, name: settings.role == .desk ? settings.deskName : UIDevice.current.name)
        link.received = { [weak self] in self?.receive($0) ?? false }
        deskExpires = settings.defaults.object(forKey: "deskExpires") as? Date
        returnKeyAfterPairing()
        shareLists()
        #if DEBUG
        prepareDemo()
        #endif
    }

    func setActive(_ active: Bool) {
        #if DEBUG
        if Launch.scenario != nil { return }
        #endif
        link.setActive(active)
        // A full iPhone may have room again.
        if !chats.isSaved { chats.save() }
        if active { Task { await refreshNotifications() } }
    }

    /// The desk's Claude key came from the companion. It goes when the pairing does, whoever ends it.
    private static let borrowed = "borrowedKey"
    private var pairing: AnyCancellable?

    private func returnKeyAfterPairing() {
        pairing = link.$peer.removeDuplicates().sink { [weak self] peer in
            guard let self, peer == nil else { return }
            if deskExpires != nil { deskExpires = nil }
            guard settings.defaults.bool(forKey: Self.borrowed) else { return }
            settings.setKey(.claude, nil)
        }
    }

    private var sharing: Set<AnyCancellable> = []
    private var lastShared = Date.distantPast

    /// Lists are the same on both phones. Each sends what it has when they connect, then every change.
    private func shareLists() {
        keepsakes.changed = { [weak self] in self?.send($0) }
        link.$peer.removeDuplicates().sink { [weak self] peer in
            if peer != nil { Task { @MainActor in self?.catchUp() } }
        }.store(in: &sharing)
        // The other phone may have been away for weeks or have been updated since.
        link.$peerOnline.removeDuplicates().sink { [weak self] isOnline in
            guard isOnline else { return }
            Task { @MainActor in if let self, self.lastShared.timeIntervalSinceNow < -600 { self.catchUp() } }
        }.store(in: &sharing)
    }

    private func catchUp() {
        guard link.isPaired else { return }
        lastShared = Date()
        send(keepsakes.snapshot)
        if settings.role == .desk { Task { _ = await link.send(.expires(AppExpiry.date)) } }
    }

    private func send(_ changes: [ListChange]) {
        guard link.isPaired, !changes.isEmpty else { return }
        // Small enough for the relay, whatever is on the list.
        let parts = stride(from: 0, to: changes.count, by: 80).map { Array(changes[$0..<min($0 + 80, changes.count)]) }
        Task { for part in parts { _ = await link.send(.lists(part)) } }
    }

    // MARK: - Messages from the other phone

    /// False if it couldn't be stored, so the other phone keeps it and tries again.
    private func receive(_ message: PeerMessage) -> Bool {
        switch message {
        case .hello: break
        case .item(let item):
            guard settings.role == .companion else { return true }
            if !inbox.items.contains(where: { $0.id == item.id }) {
                inbox.items = Array(([InboxItem(item: item)] + inbox.items).prefix(200))
            } else if !inbox.isSaved { inbox.save() }
            return inbox.isSaved
        case .claudeKey(let key):
            guard settings.role == .desk else { return true }
            // A key typed on the desk is its own. A shared one would replace it, then take it along when unpairing.
            if settings.services.contains(.claude) && !settings.defaults.bool(forKey: Self.borrowed) { keyAnswer = .received; return true }
            guard settings.setKey(.claude, key) else { return false }
            settings.defaults.set(true, forKey: Self.borrowed)
            keyAnswer = .received
        case .noKey(let declined):
            guard settings.role == .desk else { return true }
            keyAnswer = declined ? .declined : .missing
        case .expires(let date): if settings.role == .companion { deskExpires = date }
        case .lists(let changes): return keepsakes.merge(changes)
        }
        return true
    }

    func shareKey() async -> PeerLink.Delivery {
        let key = settings.key(.claude)
        return await link.send(key.isEmpty ? .noKey(declined: false) : .claudeKey(key))
    }

    var unread: Int { inbox.items.filter { !$0.isRead }.count }

    // MARK: - Links

    func open(_ url: URL) {
        guard url.scheme?.lowercased() == Brand.scheme else { return }
        if url.host() == "shortcut" { // Shortcuts is done and hands the screen back.
            if url.path() == "/error" { abilities.shortcutFailed() }
            return
        }
        guard let offer = PairingOffer(url) else { badLink = true; return }
        guard settings.role != .desk else { wrongRoleLink = true; return }
        if settings.role == nil { choose(.companion) }
        self.offer = offer
    }

    // MARK: - Notifications

    func refreshNotifications() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if status != notifications { notifications = status }
        // Tokens change, and gateway handles expire. Registering again is cheap.
        if status == .authorized, settings.role == .companion, link.isPaired { UIApplication.shared.registerForRemoteNotifications() }
    }

    func askForNotifications() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await refreshNotifications()
    }

    // MARK: - Role and data

    func choose(_ role: PeerRole) {
        link.name = role == .desk ? settings.deskName : UIDevice.current.name
        settings.role = role
    }

    func switchRole(to role: PeerRole) async {
        // A pairing always has one desk and one companion, so it can't survive.
        await link.unpair()
        await link.stopPush()
        UIApplication.shared.unregisterForRemoteNotifications()
        link.endedBy = nil
        link.name = role == .desk ? settings.deskName : UIDevice.current.name
        abilities.pending = nil
        // They would ring on a phone that can't show or cancel them.
        NamedTimers(defaults: settings.defaults, alerts: TimerNotifications()).clear()
        Alarms(defaults: settings.defaults, alerts: AlarmNotifications()).clear()
        keyAnswer = nil
        offer = nil
        settings.isSetUp = false
        settings.role = role
    }

    /// Returns false, with everything still in place, if the relay can't be told.
    func erase(evenOffline: Bool) async -> Bool {
        link.cancelCode()
        guard await link.unpair(force: evenOffline) || evenOffline else { return false }
        await link.stopPush()
        UIApplication.shared.unregisterForRemoteNotifications()
        link.endedBy = nil
        NamedTimers(defaults: settings.defaults, alerts: TimerNotifications()).clear()
        Alarms(defaults: settings.defaults, alerts: AlarmNotifications()).clear()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        chats.erase()
        inbox.erase()
        keepsakes.clear()
        keyAnswer = nil
        offer = nil
        tab = .chats
        URLCache.shared.removeAllCachedResponses()
        settings.erase()
        return true
    }

    #if DEBUG
    private func prepareDemo() {
        if Launch.has("fresh") {
            NamedTimers(defaults: settings.defaults, alerts: TimerNotifications()).clear()
        Alarms(defaults: settings.defaults, alerts: AlarmNotifications()).clear()
            settings.erase()
            chats.items = []
            inbox.items = []
            keepsakes.clear()
        }
        if Launch.has("memories") {
            _ = keepsakes.remember("I'm allergic to nuts")
            _ = keepsakes.remember("my sister is called Aino")
            _ = keepsakes.add(["milk", "rye bread", "coffee"], to: "shopping")
        }
        for (name, service) in [("HEYMAC_CLAUDE_KEY", AppSettings.Service.claude), ("HEYMAC_TAVILY_KEY", .tavily), ("HEYMAC_OPENAI_KEY", .openai)] {
            if let key = Launch.environment[name], !key.isEmpty { settings.setKey(service, key) }
        }
        if let relay = Launch.environment["HEYMAC_RELAY"].flatMap(RelayAddress.parse) { settings.relay = relay }
        for (option, role) in [("desk", PeerRole.desk), ("companion", .companion)] where Launch.has(option) {
            settings.role = role
            settings.isSetUp = true
            settings.allowsClaude = !Launch.has("noconsent")
        }
        if Launch.has("stand") { settings.layout = .stand }
        if Launch.has("inbox") {
            inbox.items = [
                .init(item: DeskItem(kind: .result, title: "Alpha 75 and Beta Low", text: "Pick Alpha for quiet.\nAlpha 75: the quieter one\nBeta Low: lasts twice as long on a charge",
                                     links: [.init(title: "Alpha 75", url: URL(string: "https://shop.example/alpha")!), .init(title: "Beta Low", url: URL(string: "https://shop.example/beta")!)])),
                .init(item: DeskItem(kind: .timer, title: "Pasta timer finished", text: "", links: [], date: Date().addingTimeInterval(-90000)), isRead: true)
            ]
        }
        if Launch.has("chats") {
            chats.items = [
                Chat(title: "Spinach dinner", messages: [.init(author: .user, text: "What can I cook with eggs and spinach?"), .init(author: .assistant, text: "Shakshuka takes 25 minutes.")]),
                Chat(title: "Reply to the landlord", messages: [.init(author: .user, text: "Make this shorter"), .init(author: .assistant, text: "Here is a shorter version.")], updated: Date().addingTimeInterval(-200000))
            ]
        }
    }
    #endif
}
