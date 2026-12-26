import CryptoKit
import Foundation

// Runs the app's pairing code against a real relay process. See check-peer.sh.
setvbuf(stdout, nil, _IONBF, 0)
if CommandLine.arguments[1] == "direct" {
    try await checkDirect()
    exit(0)
}
let relay = URL(string: CommandLine.arguments[1])!
let pid = Int32(CommandLine.arguments[2])!

func until(_ what: String, _ seconds: Double = 8, _ condition: () -> Bool) async {
    let end = Date().addingTimeInterval(seconds)
    while !condition() {
        precondition(Date() < end, "Timed out: " + what)
        try? await Task.sleep(for: .milliseconds(20))
    }
    print("ok", what)
}
func fails<T>(_ expected: RelayError, _ work: () async throws -> T) async {
    do { _ = try await work(); preconditionFailure("expected \(expected)") } catch { precondition(error as? RelayError == expected, "\(error)") }
}

// Addresses
for (text, expected) in [("relay.example.com", "https://relay.example.com"), ("https://relay.example.com/", "https://relay.example.com"),
                         ("192.168.1.5:8787", "http://192.168.1.5:8787"), ("http://pi.local:8787", "http://pi.local:8787"),
                         ("localhost:8787", "http://localhost:8787"), ("http://relay.example.com", nil), ("http://8.8.8.8", nil),
                         ("ftp://pi.local", nil), ("https://a@b.example", nil), ("http://192.168.1.5.evil.example", nil),
                         ("https://x.example/path", nil), ("", nil)] as [(String, String?)] {
    precondition(RelayAddress.parse(text)?.absoluteString == expected, "\(text): \(String(describing: RelayAddress.parse(text)))")
}

// Channel: tampering, replay, direction and wrong secrets all fail.
do {
    let a = Curve25519.KeyAgreement.PrivateKey(), b = Curve25519.KeyAgreement.PrivateKey(), secret = Data(repeating: 7, count: 32)
    var desk = try PeerChannel(role: .desk, mailbox: "m", privateKey: a, peerKey: b.publicKey.rawRepresentation, secret: secret)
    var phone = try PeerChannel(role: .companion, mailbox: "m", privateKey: b, peerKey: a.publicKey.rawRepresentation, secret: secret)
    var stranger = try PeerChannel(role: .companion, mailbox: "m", privateKey: b, peerKey: a.publicKey.rawRepresentation, secret: Data(repeating: 8, count: 32))
    let one = try desk.seal(.claudeKey("one")), two = try desk.seal(.claudeKey("two"))
    precondition((try? stranger.open(one)) == nil)
    precondition((try? desk.open(one)) == nil)
    let opened = try phone.open(two)
    precondition(opened == .claudeKey("two"))
    precondition((try? phone.open(two)) == nil && (try? phone.open(one)) == nil)
    var raw = Data(base64URL: try desk.seal(.claudeKey("three")))!
    raw[raw.count - 1] ^= 1
    precondition((try? phone.open(raw.base64URL)) == nil)
    let later = try phone.open(desk.seal(.claudeKey("four")))
    precondition(later == .claudeKey("four"))
    print("ok channel")
}

let deskVault = MemoryVault(), phoneVault = MemoryVault()
var desk = PeerLink(vault: deskVault, name: "Kitchen\ndesk", wait: 2)
var phone = PeerLink(vault: phoneVault, name: "Phone", wait: 2)
var atDesk: [PeerMessage] = [], atPhone: [PeerMessage] = []
desk.received = { atDesk.append($0); return true }
phone.received = { atPhone.append($0); return true }
desk.setActive(true)
phone.setActive(true)

let early = await desk.send(.claudeKey("x"))
precondition(early == .notPaired)
try await desk.makeCode(relay: relay)
let offer = PairingOffer(desk.code!.offer.url)!
precondition(offer.name == "Kitchen desk" && offer.secret == desk.code!.offer.secret)
// Version 2 is for codes without a relay.
precondition(PairingOffer(URL(string: offer.url.absoluteString.replacingOccurrences(of: "v=1", with: "v=2"))!) == nil)
await fails(.wrongCode) {
    try await phone.accept(PairingOffer(relay: relay, mailbox: offer.mailbox, deskKey: offer.deskKey, secret: Data(repeating: 1, count: 32), name: "x"))
}
try await phone.accept(offer)
await until("both paired") { desk.peer?.name == "Phone" && phone.peer?.name == "Kitchen desk" && desk.status == .connected }
await fails(.usedCode) { try await PeerLink(vault: MemoryVault(), name: "Third", wait: 1).accept(offer) }

let item = DeskItem(kind: .result, title: "Two keyboards", text: "Älä huoli 🎹", links: [.init(title: "Alpha", url: URL(string: "https://shop.example/a")!)])
async let first = desk.send(.item(item))
async let second = desk.send(.item(DeskItem(kind: .timer, title: "Pasta", text: "", links: [])))
let both = await [first, second]
precondition(both == [.sent, .sent])
await phone.send(.claudeKey("fake-key"))
await until("messages both ways") { atPhone.count == 2 && atDesk == [.claudeKey("fake-key")] }
precondition(atPhone.first == .item(item))
await until("peer online") { desk.peerOnline && phone.peerOnline }

// A hostile message is skipped without blocking the ones behind it.
struct Stored: Decodable { struct Channel: Decodable { let mailbox: String }; let channel: Channel; let token: String }
let stored = try JSONDecoder().decode(Stored.self, from: deskVault.read("peer")!)
try await RelayClient(base: relay).send(stored.channel.mailbox, token: stored.token, data: "AAAA", notify: nil)
_ = await desk.send(.noKey(declined: true))
await until("skips garbage") { atPhone.count == 3 }

// Offline phone, app restart, then catch up without duplicates.
phone.setActive(false)
_ = await desk.send(.item(DeskItem(kind: .result, title: "While away", text: "", links: [])))
phone = PeerLink(vault: phoneVault, name: "Phone", wait: 2)
phone.received = { atPhone.append($0); return true }
phone.setActive(true)
await until("catches up after restart") { atPhone.count == 4 }

let probe = RelayClient(base: URL(string: "http://127.0.0.1:9")!)
await fails(.unreachable) { try await probe.create(join: "x") }
desk.setActive(false)

let push = try await RelayClient(base: relay).registerPush(stored.channel.mailbox, token: stored.token, device: "abcd", environment: "development")
precondition(push)
await phone.setPushToken("00ff", environment: "development")
precondition(phone.pushAvailable == true)

desk = PeerLink(vault: deskVault, name: "Kitchen desk", wait: 2)
desk.setActive(true)
await until("desk reconnects") { desk.status == .connected }
await desk.unpair()
await until("unpairing reaches the phone") { phone.peer == nil && phone.endedBy == "Kitchen desk" && phone.status == .idle }
precondition(phoneVault.read("peer") == nil && deskVault.read("peer") == nil)

// Outage in full: a desk whose relay is gone keeps the message.
try await desk.makeCode(relay: relay)
try await phone.accept(desk.code!.offer)
await until("pairs again") { desk.isPaired }
await until("hello delivered") { phone.status == .connected && desk.status == .connected }
kill(pid, SIGTERM)
await until("notices the outage", 10) { desk.status == .unreachable }
let queued = await desk.send(.item(DeskItem(kind: .result, title: "Later", text: "", links: [])))
precondition(queued == .queued)
print("RESTART")
_ = readLine()
let count = atPhone.count
await until("delivers after the outage", 45) { atPhone.count == count + 1 }
print("Peer checks passed")
exit(0)
