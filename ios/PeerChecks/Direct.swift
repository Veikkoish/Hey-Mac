import CryptoKit
import Foundation
import Network

/// Two phones without a server, over loopback. Bonjour itself is covered by test-pair.sh.
@MainActor
func checkDirect() async throws {
    let deskVault = MemoryVault(), phoneVault = MemoryVault()
    var atDesk: [PeerMessage] = [], atPhone: [PeerMessage] = []
    func open(_ vault: MemoryVault, _ name: String, _ received: @escaping (PeerMessage) -> Void) -> PeerLink {
        let link = PeerLink(vault: vault, name: name, network: .loopback)
        link.received = received
        link.setActive(true)
        return link
    }
    @Sendable func item(_ title: String) -> PeerMessage { .item(DeskItem(kind: .result, title: title, text: "", links: [])) }
    func dial(_ key: DirectKey) async throws -> DirectWire {
        let wire = DirectWire(NWConnection(to: DirectNetwork.loopback.endpoint(key), using: key.parameters()))
        try await wire.open(within: 3)
        return wire
    }
    /// The phone's stored pairing, as someone who copied its Keychain would have it.
    struct Stored: Decodable { let channel: PeerChannel }
    func key(_ vault: MemoryVault) throws -> DirectKey { DirectKey(try JSONDecoder().decode(Stored.self, from: vault.read("peer")!).channel) }

    var desk = open(deskVault, "Kitchen\ndesk") { atDesk.append($0) }
    var phone = open(phoneVault, "Phone") { atPhone.append($0) }

    // The code names no server and no address.
    try await desk.makeCode(relay: nil)
    let offer = PairingOffer(desk.code!.offer.url)!
    precondition(offer.relay == nil && offer == PairingOffer(relay: nil, mailbox: offer.mailbox, deskKey: offer.deskKey, secret: offer.secret, name: "Kitchen desk"))
    precondition(!desk.code!.offer.url.absoluteString.contains("127.") && PairingOffer(URL(string: offer.url.absoluteString + "&r=https://evil.example")!) == nil)
    precondition(PairingOffer(URL(string: offer.url.absoluteString.replacingOccurrences(of: "v=2", with: "v=3"))!) == nil)
    await until("desk listens") { desk.status == .connected }

    // Same service, wrong secret: refused during the handshake.
    let codeKey = DirectKey(code: offer.secret)
    let impostor = NWConnection(to: DirectNetwork.loopback.endpoint(codeKey), using: DirectKey(code: Data(repeating: 1, count: 32)).parameters())
    do { try await DirectWire(impostor).open(within: 3); preconditionFailure("wrong key got in") } catch { precondition(error == .wrongKey, "\(error)") }
    print("ok wrong secret refused")

    // Knows the code but sends nonsense, or far too much. The code survives both.
    let nonsense = try await dial(codeKey)
    var answer: DirectFrame?
    nonsense.received = { answer = $0 }
    nonsense.send(.join("nonsense.hello"))
    await until("nonsense refused") { answer == .refused }
    let flood = NWConnection(to: DirectNetwork.loopback.endpoint(codeKey), using: codeKey.parameters())
    var flooded = false
    flood.stateUpdateHandler = { if case .ready = $0 { flood.send(content: Data([0x7f, 0xff, 0xff, 0xff]), completion: .idempotent) } }
    flood.start(queue: .main)
    flood.receive(minimumIncompleteLength: 65536, maximumLength: 65536) { _, _, done, error in MainActor.assumeIsolated { flooded = done || error != nil } }
    await until("oversized frame cut off") { flooded }
    precondition(desk.code != nil)

    // The answer to a join got lost: the phone never commits, the code still works.
    let halfway = try await dial(codeKey)
    let lostKey = Curve25519.KeyAgreement.PrivateKey()
    var lost = try PeerChannel(role: .companion, mailbox: offer.mailbox, privateKey: lostKey, peerKey: offer.deskKey, secret: offer.secret)
    halfway.send(.join(lostKey.publicKey.rawRepresentation.base64URL + "." + (try lost.seal(.hello(name: "Lost")))))
    try await Task.sleep(for: .milliseconds(300))
    halfway.close()
    precondition(!desk.isPaired && desk.code != nil)

    try await phone.accept(offer)
    await until("both paired directly") { desk.peer?.name == "Phone" && phone.peer == .init(name: "Kitchen desk", relay: nil) && desk.peerOnline && phone.peerOnline }
    precondition(desk.code == nil)
    let third = PeerLink(vault: MemoryVault(), name: "Third", network: .loopback)
    // Gives up after fifteen seconds, so the rest goes on meanwhile.
    let used = Task { await fails(.noDesk) { try await third.accept(offer) } }

    let a = desk, b = phone
    let sending = [Task { await a.send(item("One")) }, Task { await a.send(item("Two")) }, Task { await b.send(.claudeKey("fake-key")) }]
    var sent: [PeerLink.Delivery] = []
    for task in sending { sent.append(await task.value) }
    precondition(sent == [.sent, .sent, .sent] && atPhone.count == 2 && atDesk == [.claudeKey("fake-key")])

    // Someone with only the code can't use the pairing.
    let link = try key(phoneVault), same = try key(deskVault)
    precondition(link == same && link != codeKey && link.service != codeKey.service)

    // The phone stored it but its answer got lost: sent again, shown once.
    phone.setActive(false)
    await until("desk sees the phone leave") { !desk.peerOnline }
    let queued = await desk.send(item("Three"))
    precondition(queued == .queued)
    let deaf = try await dial(link)
    var copies: [DirectFrame] = []
    deaf.received = { copies.append($0) }
    await until("item offered") { copies.count == 1 }
    deaf.close()
    phone = open(phoneVault, "Phone") { atPhone.append($0) }
    await until("arrives after a restart") { atPhone.count == 3 }
    // A replayed frame is confirmed but not shown again.
    phone.setActive(false)
    var fake: DirectWire?
    let host = DirectHost(link, on: .loopback) { wire in
        fake = wire
        wire.received = { answer = $0 }
        wire.send(copies[0])
    }
    desk.setActive(false)
    answer = nil
    phone.setActive(true)
    await until("replay confirmed, not shown", 20) { if case .ack = answer { true } else { false } }
    precondition(atPhone.count == 3)
    host.close()
    fake?.close()

    // The desk restarts and the phone finds it again.
    desk = open(deskVault, "Kitchen desk") { atDesk.append($0) }
    await until("phone finds the desk again", 15) { desk.peerOnline && phone.peerOnline }

    // Unpaired while the other is away: told when they meet.
    desk.setActive(false)
    await until("phone notices", 15) { phone.status == .unreachable }
    let careful = await phone.unpair(force: false)
    precondition(!careful && phone.isPaired)
    await phone.unpair()
    precondition(!phone.isPaired && desk.isPaired)
    phone = open(phoneVault, "Phone") { atPhone.append($0) }
    desk = open(deskVault, "Kitchen desk") { atDesk.append($0) }
    await until("the desk hears about it", 15) { desk.peer == nil && desk.endedBy == "Phone" }
    await until("goodbye is forgotten") { phoneVault.read("farewells") == nil }
    precondition(deskVault.read("peer") == nil)

    // A pairing nobody used for months ends by itself.
    try await desk.makeCode(relay: nil)
    try await phone.accept(desk.code!.offer)
    await until("pairs again") { desk.isPaired && desk.peerOnline }
    desk.setActive(false)
    var old = try JSONSerialization.jsonObject(with: deskVault.read("peer")!) as! [String: Any]
    old["met"] = Date().timeIntervalSinceReferenceDate - 91 * 86400
    _ = deskVault.write("peer", try JSONSerialization.data(withJSONObject: old))
    desk = open(deskVault, "Kitchen desk") { atDesk.append($0) }
    precondition(!desk.isPaired && deskVault.read("peer") == nil)

    // Pairings made with a relay before this version still load.
    let relayed = MemoryVault()
    old["relay"] = "https://relay.example.com"; old["token"] = "t"; old["met"] = nil; old["stored"] = nil
    _ = relayed.write("peer", try JSONSerialization.data(withJSONObject: old))
    precondition(PeerLink(vault: relayed, name: "x").peer?.relay?.host == "relay.example.com")
    await used.value
    print("ok used code")
    print("Direct checks passed")
}
