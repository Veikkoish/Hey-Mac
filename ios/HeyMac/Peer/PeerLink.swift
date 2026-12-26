import Combine
import CryptoKit
import Foundation

/// The pairing with the other phone: makes or accepts codes, keeps one
/// connection to the relay while the app is open, and queues what can't be sent.
@MainActor
final class PeerLink: ObservableObject {
    enum Status: Equatable { case idle, connecting, connected, unreachable }
    enum Delivery: Equatable { case sent, queued, notPaired }

    struct Peer: Equatable { let name: String; let relay: URL }
    struct Code: Equatable { let offer: PairingOffer; let expires: Date }

    @Published private(set) var peer: Peer?
    @Published private(set) var status = Status.idle
    @Published private(set) var peerOnline = false
    @Published private(set) var code: Code?
    /// Name of a phone that ended the pairing, until the user pairs again or dismisses it.
    @Published var endedBy: String?
    @Published private(set) var pushAvailable: Bool?

    /// Must store the message before returning. It is gone from the relay afterwards.
    var received: (PeerMessage) -> Void = { _ in }

    private struct Waiting: Codable { let id: UUID; let message: PeerMessage; let date: Date }
    private struct Record: Codable {
        var channel: PeerChannel
        let relay: URL
        let token: String
        var name: String
        var acknowledged = 0
        var outbox: [Waiting] = []
    }
    private struct Opening { let key: Curve25519.KeyAgreement.PrivateKey; let mailbox: RelayClient.Mailbox; let client: RelayClient }

    private let vault: any Vault
    private var record: Record? {
        didSet {
            vault.write("peer", record.flatMap { try? JSONEncoder().encode($0) })
            let next = record.map { Peer(name: $0.name, relay: $0.relay) }
            if next != peer { peer = next }
        }
    }
    private var opening: Opening?
    private var loop: Task<Void, Never>?
    private var flushing: Task<Void, Never>?
    private var pushToken: (device: String, environment: String)?
    private var running = false
    private let wait: Int
    var name: String

    init(vault: any Vault, name: String, wait: Int = 25) {
        self.vault = vault
        self.name = name
        self.wait = wait
        record = vault.read("peer").flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
        peer = record.map { Peer(name: $0.name, relay: $0.relay) }
    }

    var isPaired: Bool { record != nil }

    // MARK: - Pairing

    /// Desk: opens a mailbox and publishes a code.
    func makeCode(relay: URL) async throws {
        cancelCode()
        let client = RelayClient(base: relay)
        let key = Curve25519.KeyAgreement.PrivateKey()
        let secret = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let join = Data(SHA256.hash(data: Data(PairingOffer.joinToken(secret).utf8))).base64URL
        let mailbox = try await client.create(join: join)
        guard !Task.isCancelled else {
            Task { try? await client.remove(mailbox.id, token: mailbox.token) }
            throw CancellationError()
        }
        let offer = PairingOffer(relay: relay, mailbox: mailbox.id, deskKey: key.publicKey.rawRepresentation, secret: secret, name: name)
        opening = Opening(key: key, mailbox: mailbox, client: client)
        // Count from here, the relay's clock may differ.
        code = Code(offer: offer, expires: Date().addingTimeInterval(600))
        endedBy = nil
        restart()
    }

    func cancelCode() {
        guard let old = opening else { return }
        opening = nil
        code = nil
        Task { try? await old.client.remove(old.mailbox.id, token: old.mailbox.token) }
        restart()
    }

    /// Companion: joins the desk behind a code. Replaces an earlier pairing only on success.
    func accept(_ offer: PairingOffer) async throws {
        let key = Curve25519.KeyAgreement.PrivateKey()
        var channel = try PeerChannel(role: .companion, mailbox: offer.mailbox, privateKey: key, peerKey: offer.deskKey, secret: offer.secret)
        let hello = key.publicKey.rawRepresentation.base64URL + "." + (try channel.seal(.hello(name: name)))
        let client = RelayClient(base: offer.relay)
        let token = try await client.join(offer.mailbox, token: PairingOffer.joinToken(offer.secret),
                                          hello: Data(hello.utf8).base64URL)
        let old = record
        flushing?.cancel()
        flushing = nil
        record = Record(channel: channel, relay: offer.relay, token: token, name: offer.name)
        endedBy = nil
        if let old { Task { try? await RelayClient(base: old.relay).remove(old.channel.mailbox, token: old.token) } }
        restart()
        await registerPush()
    }

    /// Desk: a phone arrived with a code. Only someone who saw it can produce a readable hello.
    private func admit(_ hello: String, _ entry: Int) {
        guard let opening, let offer = code?.offer else { return }
        let parts = Data(base64URL: hello).map { String(decoding: $0, as: UTF8.self) }?.components(separatedBy: ".") ?? []
        guard parts.count == 2, let peerKey = Data(base64URL: parts[0]),
              var channel = try? PeerChannel(role: .desk, mailbox: offer.mailbox, privateKey: opening.key, peerKey: peerKey, secret: offer.secret),
              case .hello(let theirs)? = try? channel.open(parts[1]) else {
            cancelCode()
            return
        }
        self.opening = nil
        code = nil
        record = Record(channel: channel, relay: offer.relay, token: opening.mailbox.token, name: PeerName.clean(theirs), acknowledged: entry)
        Task { await send(.hello(name: name)) }
    }

    /// Ends the pairing on both phones. False means the relay didn't confirm it.
    @discardableResult
    func unpair(force: Bool = true) async -> Bool {
        guard let old = record else { return true }
        var told = true
        do { try await RelayClient(base: old.relay).remove(old.channel.mailbox, token: old.token) } catch { told = false }
        if told || force, record?.channel.mailbox == old.channel.mailbox { forget() }
        return told
    }

    private func forget() {
        flushing?.cancel()
        flushing = nil
        record = nil
        pushAvailable = nil
        peerOnline = false
        restart()
    }

    // MARK: - Sending

    @discardableResult
    func send(_ message: PeerMessage) async -> Delivery {
        guard record != nil else { return .notPaired }
        let item = Waiting(id: UUID(), message: message, date: Date())
        let fresh = record!.outbox.filter { $0.date.timeIntervalSinceNow > -7 * 86400 }
        record!.outbox = fresh.suffix(99) + [item]
        await flush()
        guard let record else { return .notPaired }
        return record.outbox.contains { $0.id == item.id } ? .queued : .sent
    }

    private func flush() async {
        while let current = flushing {
            await current.value
            // The finished pass may have started before the newest message was queued.
            if flushing == current { flushing = nil }
        }
        guard record?.outbox.isEmpty == false else { return }
        let pass = Task { await drain() }
        flushing = pass
        await pass.value
        if flushing == pass { flushing = nil }
    }

    private func drain() async {
        while !Task.isCancelled, let next = record?.outbox.first {
            // Store the used number before sending. Gaps are fine, reuse isn't.
            guard let sealed = try? record!.channel.seal(next.message) else { return }
            let now = record!
            do {
                try await RelayClient(base: now.relay).send(now.channel.mailbox, token: now.token, data: sealed, notify: next.message.notice)
                guard record?.channel.mailbox == now.channel.mailbox else { return }
                record!.outbox.removeAll { $0.id == next.id }
            } catch {
                if case RelayError.ended = error, record?.channel.mailbox == now.channel.mailbox { ended() }
                return
            }
        }
    }

    // MARK: - Receiving

    /// Keep a connection only while the app is on screen.
    func setActive(_ active: Bool) {
        guard running != active else { return }
        running = active
        restart()
    }

    private func restart() {
        loop?.cancel()
        loop = nil
        guard running, record != nil || opening != nil else { status = .idle; peerOnline = false; return }
        if status != .connected { status = .connecting }
        loop = Task { [weak self] in await self?.listen() }
    }

    private func listen() async {
        var pause = 1.0
        var first = true
        while !Task.isCancelled {
            guard let (client, id, token, after) = target else { return }
            do {
                // Answer the first round at once so the status is honest right away.
                let batch = try await client.poll(id, token: token, after: after, wait: first ? 0 : wait)
                guard !Task.isCancelled else { return }
                first = false
                pause = 1
                status = .connected
                peerOnline = batch.peerOnline
                for entry in batch.messages { handle(entry, mailbox: id) }
                if record?.outbox.isEmpty == false { await flush() }
            } catch RelayError.ended {
                guard !Task.isCancelled else { return }
                if record?.channel.mailbox == id { ended() } else if opening?.mailbox.id == id { opening = nil; code = nil; status = .idle }
                return
            } catch {
                guard !Task.isCancelled else { return }
                status = .unreachable
                peerOnline = false
                first = true
                try? await Task.sleep(for: .seconds(pause))
                pause = min(30, pause * 2)
            }
        }
    }

    private var target: (RelayClient, String, String, Int)? {
        if let opening { return (opening.client, opening.mailbox.id, opening.mailbox.token, 0) }
        return record.map { (RelayClient(base: $0.relay), $0.channel.mailbox, $0.token, $0.acknowledged) }
    }

    private func handle(_ entry: RelayClient.Entry, mailbox: String) {
        if let hello = entry.hello {
            if opening?.mailbox.id == mailbox { admit(hello, entry.n) }
            return
        }
        guard record?.channel.mailbox == mailbox, entry.n > record!.acknowledged else { return }
        var channel = record!.channel
        let message = entry.data.flatMap { try? channel.open($0) } ?? nil
        if case .hello(let name) = message { record!.name = PeerName.clean(name) } else if let message { received(message) }
        // Unreadable messages are acknowledged too, or they would block the queue.
        record!.channel = channel
        record!.acknowledged = entry.n
    }

    private func ended() {
        endedBy = record?.name
        forget()
    }

    // MARK: - Push

    func setPushToken(_ device: String, environment: String) async {
        pushToken = (device, environment)
        await registerPush()
    }

    func stopPush() async {
        pushToken = nil
        pushAvailable = nil
        if let record { try? await RelayClient(base: record.relay).stopPush(record.channel.mailbox, token: record.token) }
    }

    private func registerPush() async {
        guard let pushToken, let now = record, now.channel.role == .companion else { return }
        let result = try? await RelayClient(base: now.relay)
            .registerPush(now.channel.mailbox, token: now.token, device: pushToken.device, environment: pushToken.environment)
        if record?.channel.mailbox == now.channel.mailbox { pushAvailable = result }
    }
}
