import CryptoKit
import Foundation
import Network

/// Two phones on the same Wi-Fi, no server. The desk announces a random-looking
/// name with Bonjour and the companion connects to it. Both ends prove they hold
/// the same key during the TLS handshake, before a single byte is read.
nonisolated struct DirectKey: Codable, Equatable, Sendable {
    let secret: Data
    private let isCode: Bool

    /// While a code is on screen. Anyone who saw the code can derive it.
    init(code: Data) { secret = Self.derive(code, "heymac1 direct code"); isCode = true }
    /// After pairing. Depends on the key exchange too, so a photo of the code isn't enough.
    init(_ channel: PeerChannel) { secret = Self.derive(channel.shared, "heymac1 direct link"); isCode = false }

    /// What the desk announces. It changes every day, so nobody can follow a phone around by it.
    /// Codes live for minutes and keep one name.
    func service(_ date: Date = Date()) -> String {
        let day = isCode ? "" : " \(Int(date.timeIntervalSince1970 / 86400))"
        return Self.derive(secret, "heymac1 direct name" + day).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// Near midnight the two clocks may disagree about the day.
    func neighbour(_ date: Date = Date()) -> Date {
        let time = date.timeIntervalSince1970.truncatingRemainder(dividingBy: 86400)
        return time < 3600 ? date.addingTimeInterval(-86400) : time > 82800 ? date.addingTimeInterval(86400) : date
    }

    private static func derive(_ key: Data, _ purpose: String) -> Data {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key), info: Data(purpose.utf8), outputByteCount: 32)
            .withUnsafeBytes { Data($0) }
    }

    func parameters() -> NWParameters {
        let tls = NWProtocolTLS.Options(), options = tls.securityProtocolOptions
        func bytes(_ data: Data) -> dispatch_data_t { data.withUnsafeBytes { DispatchData(bytes: $0) } as dispatch_data_t }
        sec_protocol_options_add_pre_shared_key(options, bytes(Self.derive(secret, "heymac1 direct tls")), bytes(Data("heymac".utf8)))
        sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        // Pre-shared keys need 1.2 in Network.framework. Messages have their own encryption inside.
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.prohibitedInterfaceTypes = [.cellular]
        return parameters
    }
}

/// Where the desk is found. Checks on a Mac use loopback, which needs no Bonjour.
nonisolated enum DirectNetwork: Sendable {
    case wifi, loopback
    static let type = "_heymac._tcp"

    func endpoint(_ key: DirectKey, _ date: Date = Date()) -> NWEndpoint {
        switch self {
        case .wifi: .service(name: key.service(date), type: Self.type, domain: "local.", interface: nil)
        case .loopback: .hostPort(host: "127.0.0.1", port: Self.port(key, date))
        }
    }

    func listener(_ key: DirectKey) throws -> NWListener {
        let parameters = key.parameters()
        switch self {
        case .wifi:
            let listener = try NWListener(using: parameters)
            var service = NWListener.Service(name: key.service(), type: Self.type)
            // A renamed service would never be found. Failing lets the host try again.
            service.noAutoRename = true
            listener.service = service
            return listener
        case .loopback:
            parameters.allowLocalEndpointReuse = true
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: Self.port(key))
            return try NWListener(using: parameters)
        }
    }

    private static func port(_ key: DirectKey, _ date: Date = Date()) -> NWEndpoint.Port {
        NWEndpoint.Port(rawValue: 20000 + (UInt16(key.service(date).prefix(4), radix: 16) ?? 0) % 25000)!
    }
}

nonisolated enum DirectFrame: Codable, Sendable, Equatable {
    /// Companion, over the code's key: its public key and a sealed hello.
    case join(String)
    /// Desk: a sealed hello back.
    case joined(String)
    case refused
    /// Another phone is finishing. Ask again in a moment.
    case busy
    case message(id: UUID, data: String)
    /// The other phone ended the pairing.
    case bye(id: UUID)
    /// Stored, or done.
    case ack(id: UUID)
    case ping
}

/// One authenticated connection carrying small JSON frames.
@MainActor
final class DirectWire {
    enum End: Error, Equatable { case closed, wrongKey, denied, missing }
    static let largest = 128 * 1024

    var received: (DirectFrame) -> Void = { _ in }
    private(set) var isOpen = false
    private let connection: NWConnection
    private var opened: ((Result<Void, End>) -> Void)?
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var isOver = false
    /// Stays alive while connected, whoever else forgets about it.
    private var itself: DirectWire?
    private var heard = ContinuousClock.now
    private var watch: Task<Void, Never>?

    init(_ connection: NWConnection) { self.connection = connection }

    /// Calls back once: open and authenticated, or why not.
    func open(within seconds: Double = 6, _ done: @escaping (Result<Void, End>) -> Void) {
        guard !isOver else { done(.failure(.closed)); return }
        itself = self
        opened = done
        connection.stateUpdateHandler = { [weak self] state in MainActor.assumeIsolated { self?.changed(state) } }
        connection.start(queue: .main)
        watch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.over(.missing)
        }
    }

    func open(within seconds: Double = 6) async throws(End) {
        let result = await withCheckedContinuation { done in open(within: seconds) { done.resume(returning: $0) } }
        try result.get()
    }

    private func changed(_ state: NWConnection.State) {
        switch state {
        case .ready:
            guard !isOver, !isOpen else { return }
            isOpen = true
            heard = .now
            watch?.cancel()
            watch = Task { [weak self] in await self?.keepAlive() }
            read()
            opened?(.success(()))
            opened = nil
        case .waiting(let error), .failed(let error): over(isOpen ? .closed : reason(error))
        case .cancelled: over(.closed)
        default: break
        }
    }

    private func reason(_ error: NWError) -> End {
        if connection.currentPath?.unsatisfiedReason == .localNetworkDenied { return .denied }
        switch error {
        case .tls: return .wrongKey
        case .dns(let code) where code == DirectHost.policyDenied: return .denied
        default: return .missing
        }
    }

    private func over(_ end: End) {
        guard !isOver else { return }
        isOver = true
        isOpen = false
        watch?.cancel()
        connection.cancel()
        itself = nil
        opened?(.failure(end))
        opened = nil
        for continuation in waiting { continuation.resume() }
        waiting = []
    }

    func close() { over(.closed) }

    /// Returns when the connection is gone, for whatever reason.
    func finished() async {
        guard !isOver else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// A suspended or vanished phone sends no goodbye. Silence means it's gone.
    private func keepAlive() async {
        while !Task.isCancelled {
            send(.ping)
            try? await Task.sleep(for: .seconds(8))
            if heard.duration(to: .now) > .seconds(20) { over(.closed) }
        }
    }

    func send(_ frame: DirectFrame, thenClose: Bool = false) {
        guard isOpen, let body = try? JSONEncoder().encode(frame), body.count <= Self.largest else { return }
        let header = withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) }
        connection.send(content: header + body, completion: .contentProcessed { [weak self] error in
            MainActor.assumeIsolated { if error != nil || thenClose { self?.over(.closed) } }
        })
    }

    private func read() {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] header, _, _, _ in
            MainActor.assumeIsolated {
                guard let self, let header, header.count == 4 else { self?.over(.closed); return }
                let count = header.reduce(0) { $0 << 8 | Int($1) }
                guard (1...Self.largest).contains(count) else { self.over(.closed); return }
                self.connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] body, _, _, _ in
                    MainActor.assumeIsolated {
                        guard let self, let body, body.count == count else { self?.over(.closed); return }
                        guard !self.isOver else { return }
                        self.heard = .now
                        // Frames from a newer version are skipped.
                        if let frame = try? JSONDecoder().decode(DirectFrame.self, from: body), frame != .ping { self.received(frame) }
                        if !self.isOver { self.read() }
                    }
                }
            }
        }
    }
}

/// The desk's side: announces one key and hands over connections that proved it.
@MainActor
final class DirectHost {
    enum State { case starting, ready, denied }
    nonisolated static let policyDenied: DNSServiceErrorType = -65570

    private let key: DirectKey
    private let network: DirectNetwork
    private let changed: (State) -> Void
    private let arrived: (DirectWire) -> Void
    private var listener: NWListener?
    private var strangers: [ObjectIdentifier: DirectWire] = [:]
    private var order: [ObjectIdentifier] = []
    private var again: Task<Void, Never>?
    private var isClosed = false

    init(_ key: DirectKey, on network: DirectNetwork, changed: @escaping (State) -> Void = { _ in }, arrived: @escaping (DirectWire) -> Void) {
        (self.key, self.network, self.changed, self.arrived) = (key, network, changed, arrived)
        start()
    }

    private func start() {
        guard !isClosed else { return }
        guard let listener = try? network.listener(key) else { retry(); return }
        self.listener = listener
        listener.newConnectionLimit = NWListener.InfiniteConnectionLimit
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            MainActor.assumeIsolated {
                guard let self, let listener, listener === self.listener else { return }
                switch state {
                case .ready: self.changed(.ready)
                case .waiting(let error), .failed(let error):
                    if case .dns(Self.policyDenied) = error { self.changed(.denied) } else { self.changed(.starting) }
                    // Covers a changed network, a name still in use, and access granted a moment later.
                    self.retry()
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in MainActor.assumeIsolated { self?.admit(connection) } }
        listener.start(queue: .main)
    }

    private func retry() {
        listener?.cancel()
        listener = nil
        again?.cancel()
        again = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.start() }
        }
    }

    private func admit(_ connection: NWConnection) {
        // Nobody unproven gets to hold more than a few connections, or for long.
        // The oldest makes room, so silent ones can't keep the companion out.
        order.removeAll { strangers[$0] == nil }
        if strangers.count >= 8, let oldest = order.first, let old = strangers.removeValue(forKey: oldest) { old.close() }
        let wire = DirectWire(connection), id = ObjectIdentifier(wire)
        strangers[id] = wire
        order.append(id)
        wire.open(within: 5) { [weak self] result in
            guard let self, strangers.removeValue(forKey: id) != nil else { return }
            if case .success = result, !isClosed { arrived(wire) } else { wire.close() }
        }
    }

    func close() {
        isClosed = true
        again?.cancel()
        listener?.cancel()
        listener = nil
        let left = strangers.values
        strangers = [:]
        for wire in left { wire.close() }
    }
}
