import Combine
import CryptoKit
import Foundation
import Network

/// The pairing with the other phone: makes or accepts codes, keeps one
/// connection while the app is open, and queues what can't be sent. The phones talk
/// directly over the same Wi-Fi, or through a relay if the pairing was made with one.
@MainActor
final class PeerLink: ObservableObject {
    enum Status: Equatable {
        case idle, connecting, connected
        /// The relay doesn't answer, or no desk was found on this Wi-Fi.
        case unreachable
        /// iOS keeps the app off the local network.
        case blocked
    }
    enum Delivery: Equatable { case sent, queued, notPaired }

    struct Peer: Equatable { let name: String; let relay: URL? }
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
        /// Both nil when the phones talk directly.
        let relay: URL?
        let token: String?
        var name: String
        var acknowledged = 0
        var outbox: [Waiting] = []
        /// Direct only: when the phones last met, and what already arrived.
        var met: Date?
        var stored: [UUID]?

        var client: RelayClient? { relay.map(RelayClient.init) }
        var direct: DirectKey? { relay == nil ? DirectKey(channel) : nil }
    }
    private struct Opening {
        let key: Curve25519.KeyAgreement.PrivateKey
        /// Nil for a direct code.
        let mailbox: (box: RelayClient.Mailbox, client: RelayClient)?
        /// A phone that knew the code. It counts once it connects with the new key.
        var candidate: Record?
    }
    /// A pairing that ended here while the other phone was away. It still has to hear.
    private struct Farewell: Codable, Equatable { let key: DirectKey; let role: PeerRole; let date: Date }
    private static let lifetime: TimeInterval = 90 * 86400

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

    private let network: DirectNetwork
    private var wire: DirectWire?
    private var codeHost: DirectHost?
    private var linkHost: DirectHost?
    private var answers: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var partings: [Task<Void, Never>] = []
    private var partingHosts: [DirectHost] = []
    private var farewells: [Farewell] {
        didSet { vault.write("farewells", farewells.isEmpty ? nil : try? JSONEncoder().encode(farewells)) }
    }

    init(vault: any Vault, name: String, wait: Int = 25, network: DirectNetwork = .wifi) {
        self.vault = vault
        self.name = name
        self.wait = wait
        self.network = network
        farewells = vault.read("farewells").flatMap { try? JSONDecoder().decode([Farewell].self, from: $0) } ?? []
        record = vault.read("peer").flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
        peer = record.map { Peer(name: $0.name, relay: $0.relay) }
    }

    var isPaired: Bool { record != nil }

    // MARK: - Pairing

    /// Desk: publishes a code. With a relay it opens a mailbox there first.
    func makeCode(relay: URL?) async throws {
        cancelCode()
        guard let relay else {
            let key = Curve25519.KeyAgreement.PrivateKey()
            func random(_ bytes: Int) -> Data { SymmetricKey(size: .init(bitCount: bytes * 8)).withUnsafeBytes { Data($0) } }
            let offer = PairingOffer(relay: nil, mailbox: random(16).base64URL, deskKey: key.publicKey.rawRepresentation, secret: random(32), name: name)
            opening = Opening(key: key, mailbox: nil)
            code = Code(offer: offer, expires: Date().addingTimeInterval(600))
            endedBy = nil
            restart()
            return
        }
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
        opening = Opening(key: key, mailbox: (mailbox, client))
        // Count from here, the relay's clock may differ.
        code = Code(offer: offer, expires: Date().addingTimeInterval(600))
        endedBy = nil
        restart()
    }

    func cancelCode() {
        guard let old = opening else { return }
        opening = nil
        code = nil
        if let (box, client) = old.mailbox { Task { try? await client.remove(box.id, token: box.token) } }
        restart()
    }

    /// Companion: joins the desk behind a code. Replaces an earlier pairing only on success.
    func accept(_ offer: PairingOffer) async throws {
        let key = Curve25519.KeyAgreement.PrivateKey()
        var channel = try PeerChannel(role: .companion, mailbox: offer.mailbox, privateKey: key, peerKey: offer.deskKey, secret: offer.secret)
        let hello = key.publicKey.rawRepresentation.base64URL + "." + (try channel.seal(.hello(name: name)))
        let next: Record
        if let relay = offer.relay {
            let token = try await RelayClient(base: relay).join(offer.mailbox, token: PairingOffer.joinToken(offer.secret),
                                                                hello: Data(hello.utf8).base64URL)
            next = Record(channel: channel, relay: relay, token: token, name: offer.name)
        } else {
            let answer = try await join(DirectKey(code: offer.secret), hello)
            guard case .hello(let theirs)? = try? channel.open(answer) else { throw RelayError.wrongCode }
            next = Record(channel: channel, relay: nil, token: nil, name: PeerName.clean(theirs), met: Date())
        }
        let old = record
        flushing?.cancel()
        flushing = nil
        record = next
        endedBy = nil
        if let old {
            if let client = old.client, let token = old.token { Task { try? await client.remove(old.channel.mailbox, token: token) } } else { remember(old) }
        }
        restart()
        await registerPush()
    }

    /// Desk: a phone arrived with a code. Only someone who saw it can produce a readable hello.
    private func admit(_ hello: String, _ entry: Int) {
        guard let mailbox = opening?.mailbox?.box, let offer = code?.offer else { return }
        guard let (channel, theirs) = check(Data(base64URL: hello).map { String(decoding: $0, as: UTF8.self) } ?? "") else {
            cancelCode()
            return
        }
        opening = nil
        code = nil
        record = Record(channel: channel, relay: offer.relay, token: mailbox.token, name: theirs, acknowledged: entry)
        Task { await send(.hello(name: name)) }
    }

    private func check(_ hello: String) -> (PeerChannel, String)? {
        guard let opening, let offer = code?.offer else { return nil }
        let parts = hello.components(separatedBy: ".")
        guard parts.count == 2, let peerKey = Data(base64URL: parts[0]),
              var channel = try? PeerChannel(role: .desk, mailbox: offer.mailbox, privateKey: opening.key, peerKey: peerKey, secret: offer.secret),
              case .hello(let theirs)? = try? channel.open(parts[1]) else { return nil }
        return (channel, PeerName.clean(theirs))
    }

    /// Ends the pairing on both phones. False means the other side didn't confirm it.
    /// A direct pairing then tells the other phone the next time they meet.
    @discardableResult
    func unpair(force: Bool = true) async -> Bool {
        guard let old = record else { return true }
        var told = true
        if let client = old.client, let token = old.token {
            do { try await client.remove(old.channel.mailbox, token: token) } catch { told = false }
        } else {
            let id = UUID()
            told = await ask(.bye(id: id), id)
            if !told && force { remember(old) }
        }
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
                if let client = now.client, let token = now.token {
                    try await client.send(now.channel.mailbox, token: token, data: sealed, notify: next.message.notice)
                } else if !(await ask(.message(id: next.id, data: sealed), next.id)) { return }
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
        closeDirect()
        partWays()
        guard running, record != nil || opening != nil else { status = .idle; peerOnline = false; return }
        if opening == nil, let record, record.relay == nil, (record.met ?? Date()).timeIntervalSinceNow < -Self.lifetime { ended(); return }
        if status != .connected { status = .connecting }
        let direct = opening.map { $0.mailbox == nil } ?? (record?.relay == nil)
        if !direct { loop = Task { [weak self] in await self?.listen() } }
        else if opening != nil || record?.channel.role == .desk { host() }
        else { loop = Task { [weak self] in await self?.dial() } }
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
                if record?.channel.mailbox == id { ended() } else if opening?.mailbox?.box.id == id { opening = nil; code = nil; status = .idle }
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
        if let (box, client) = opening?.mailbox { return (client, box.id, box.token, 0) }
        guard let record, let client = record.client, let token = record.token else { return nil }
        return (client, record.channel.mailbox, token, record.acknowledged)
    }

    private func handle(_ entry: RelayClient.Entry, mailbox: String) {
        if let hello = entry.hello {
            if opening?.mailbox?.box.id == mailbox { admit(hello, entry.n) }
            return
        }
        guard record?.channel.mailbox == mailbox, entry.n > record!.acknowledged else { return }
        if let data = entry.data { take(data) }
        // Unreadable messages are acknowledged too, or they would block the queue.
        record?.acknowledged = entry.n
    }

    private func take(_ data: String) {
        var channel = record!.channel
        let message = (try? channel.open(data)) ?? nil
        if case .hello(let name) = message { record!.name = PeerName.clean(name) } else if let message { received(message) }
        record?.channel = channel
    }

    private func ended() {
        endedBy = record?.name
        forget()
    }

    // MARK: - Direct, over the same Wi-Fi

    private func closeDirect() {
        codeHost?.close(); codeHost = nil
        linkHost?.close(); linkHost = nil
        let old = wire
        wire = nil
        old?.close()
        giveUp()
    }

    /// Nobody will answer these any more. Unsent items stay in the outbox.
    private func giveUp() {
        let open = answers
        answers = [:]
        for answer in open.values { answer.resume(returning: false) }
    }

    private func host() {
        let state: (DirectHost.State) -> Void = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready: status = .connected
            case .denied: status = .blocked
            case .starting: status = .connecting
            }
        }
        if opening != nil, let code {
            codeHost = DirectHost(DirectKey(code: code.offer.secret), on: network, changed: state) { [weak self] wire in self?.greet(wire) }
            let left = code.expires.timeIntervalSinceNow
            loop = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, left)))
                // The code stays visible as expired. It just stops working.
                if !Task.isCancelled { self?.closeDirect() }
            }
        } else if let key = record?.direct {
            linkHost = DirectHost(key, on: network, changed: state) { [weak self] wire in self?.adopt(wire) }
            watchCalendar()
        }
    }

    private func watchCalendar() {
        loop = Task { [weak self] in
            // The desk stays open for weeks, so look at the date now and then.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
                guard !Task.isCancelled, let self else { return }
                if wire != nil { record?.met = Date() } else if (record?.met ?? Date()).timeIntervalSinceNow < -Self.lifetime { ended() }
            }
        }
    }

    /// Desk: someone who saw the code. A bad hello costs them the connection, not us the code.
    private func greet(_ wire: DirectWire) {
        wire.received = { [weak self, weak wire] frame in
            guard let self, let wire, case .join(let hello) = frame else { return }
            guard opening != nil, let (checked, theirs) = check(hello) else { wire.send(.refused, thenClose: true); return }
            var channel = checked
            guard let answer = try? channel.seal(.hello(name: name)) else { return }
            let candidate = Record(channel: channel, relay: nil, token: nil, name: theirs, met: Date())
            opening?.candidate = candidate
            // Listening starts before the answer, so the phone finds it right away. The same phone may ask again.
            linkHost?.close()
            linkHost = DirectHost(DirectKey(channel), on: network) { [weak self] wire in self?.adopt(wire) }
            wire.send(.joined(answer))
        }
    }

    /// An open connection with the pairing's own key. The newest one wins.
    private func adopt(_ next: DirectWire) {
        if let candidate = opening?.candidate {
            opening = nil
            code = nil
            codeHost?.close()
            codeHost = nil
            record = candidate
            loop?.cancel()
            watchCalendar()
        }
        guard record?.relay == nil, record != nil else { next.close(); return }
        let old = wire
        wire = next
        old?.close()
        giveUp()
        next.received = { [weak self, weak next] frame in
            guard let self, let next, wire === next else { return }
            hear(frame, on: next)
        }
        record!.met = Date()
        status = .connected
        peerOnline = true
        Task { [weak self] in
            await self?.flush()
            await next.finished()
            guard let self, wire === next else { return }
            wire = nil
            peerOnline = false
            giveUp()
        }
    }

    private func hear(_ frame: DirectFrame, on wire: DirectWire) {
        switch frame {
        case .message(let id, let data):
            guard record != nil else { return }
            // The answer got lost last time, not the message.
            if record!.stored?.contains(id) != true {
                take(data)
                let stored = Array(((record?.stored ?? []) + [id]).suffix(200))
                record?.stored = stored
            }
            wire.send(.ack(id: id))
        case .ack(let id): answers.removeValue(forKey: id)?.resume(returning: true)
        case .bye(let id):
            self.wire = nil
            wire.send(.ack(id: id), thenClose: true)
            ended()
        case .join, .joined, .refused, .ping: break
        }
    }

    /// Sends a frame and waits for the other phone to confirm it.
    private func ask(_ frame: DirectFrame, _ id: UUID) async -> Bool {
        guard let wire, wire.isOpen else { return false }
        return await withCheckedContinuation { answer in
            answers[id]?.resume(returning: false)
            answers[id] = answer
            wire.send(frame)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                self?.answers.removeValue(forKey: id)?.resume(returning: false)
            }
        }
    }

    /// Companion: keeps looking for the desk while the app is open.
    private func dial() async {
        var pause = 1.0
        while !Task.isCancelled, let key = record?.direct {
            let next = DirectWire(NWConnection(to: network.endpoint(key), using: key.parameters()))
            do {
                try await next.open()
                guard !Task.isCancelled else { next.close(); return }
                pause = 1
                adopt(next)
                await next.finished()
            } catch {
                guard !Task.isCancelled else { return }
                status = error == .denied ? .blocked : .unreachable
                peerOnline = false
            }
            try? await Task.sleep(for: .seconds(pause))
            pause = min(8, pause * 2)
        }
    }

    /// Companion: shows the desk that it knows the code. Keeps trying for a while,
    /// because iOS may still be asking about the local network.
    private func join(_ key: DirectKey, _ hello: String) async throws -> String {
        let end = ContinuousClock.now.advanced(by: .seconds(15))
        var problem = RelayError.noDesk
        repeat {
            let wire = DirectWire(NWConnection(to: network.endpoint(key), using: key.parameters()))
            defer { wire.close() }
            do {
                try await wire.open(within: 5)
                var answer: DirectFrame?
                wire.received = { [weak wire] in answer = $0; wire?.close() }
                wire.send(.join(hello))
                let slow = Task { try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { wire.close() } }
                await wire.finished()
                slow.cancel()
                if case .joined(let text)? = answer { return text }
                if answer == .refused { throw RelayError.wrongCode }
            } catch DirectWire.End.wrongKey { throw RelayError.wrongCode
            } catch DirectWire.End.denied { problem = .localNetworkOff
            } catch let error as RelayError { throw error
            } catch { problem = .noDesk }
            try await Task.sleep(for: .seconds(1))
        } while ContinuousClock.now < end
        throw problem
    }

    // MARK: Goodbyes the other phone missed

    private func remember(_ old: Record) {
        guard let key = old.direct else { return }
        farewells = (farewells + [Farewell(key: key, role: old.channel.role, date: Date())]).suffix(4)
    }

    private func partWays() {
        for task in partings { task.cancel() }
        for host in partingHosts { host.close() }
        partings = []
        partingHosts = []
        let fresh = farewells.filter { $0.date.timeIntervalSinceNow > -Self.lifetime }
        if fresh != farewells { farewells = fresh }
        guard running else { return }
        for farewell in fresh {
            if farewell.role == .desk {
                partingHosts.append(DirectHost(farewell.key, on: network) { [weak self] wire in Task { await self?.tell(farewell, wire) } })
            } else {
                partings.append(Task { [weak self, network] in
                    while !Task.isCancelled {
                        let wire = DirectWire(NWConnection(to: network.endpoint(farewell.key), using: farewell.key.parameters()))
                        if (try? await wire.open()) != nil, await self?.tell(farewell, wire) == true { return }
                        wire.close()
                        try? await Task.sleep(for: .seconds(20))
                    }
                })
            }
        }
    }

    @discardableResult
    private func tell(_ farewell: Farewell, _ wire: DirectWire) async -> Bool {
        let id = UUID()
        var told = false
        wire.received = { [weak wire] in if $0 == .ack(id: id) { told = true; wire?.close() } }
        wire.send(.bye(id: id))
        let slow = Task { try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { wire.close() } }
        await wire.finished()
        slow.cancel()
        if told { farewells.removeAll { $0 == farewell } }
        return told
    }

    // MARK: - Push

    func setPushToken(_ device: String, environment: String) async {
        pushToken = (device, environment)
        await registerPush()
    }

    func stopPush() async {
        pushToken = nil
        pushAvailable = nil
        if let record, let client = record.client, let token = record.token { try? await client.stopPush(record.channel.mailbox, token: token) }
    }

    private func registerPush() async {
        guard let pushToken, let now = record, now.channel.role == .companion, let client = now.client, let token = now.token else { return }
        let result = try? await client
            .registerPush(now.channel.mailbox, token: token, device: pushToken.device, environment: pushToken.environment)
        if record?.channel.mailbox == now.channel.mailbox { pushAvailable = result }
    }
}
