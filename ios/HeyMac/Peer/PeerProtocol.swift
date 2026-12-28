import CryptoKit
import Foundation

nonisolated enum PeerRole: String, Codable, Sendable {
    case desk, companion
    var other: PeerRole { self == .desk ? .companion : .desk }
}

/// Everything the phones say to each other. Unknown messages from a newer
/// version fail to decode and are skipped.
nonisolated enum PeerMessage: Codable, Sendable, Equatable {
    case hello(name: String)
    case item(DeskItem)
    case claudeKey(String)
    /// The companion has no key, or its owner chose not to share it.
    case noKey(declined: Bool)
    /// Things added to or taken off the shared lists.
    case lists([ListChange])
    /// When the desk app stops opening, if it was installed with a free account.
    case expires(Date?)

    /// The only thing about a message the relay learns besides its size.
    var notice: String? {
        guard case .item(let item) = self else { return nil }
        return item.kind == .timer ? "timer" : "item"
    }
}

/// The latest word on one thing on one list. The newest wins, whichever phone it came from.
nonisolated struct ListChange: Codable, Sendable, Equatable, Identifiable {
    let list: String
    let item: String
    let isOn: Bool
    let date: Date
    var id: String { Self.key(list, item) }
    static func key(_ list: String, _ item: String) -> String {
        "\(list)|\(item)".folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// Something the desk sent on request, or a finished timer.
nonisolated struct DeskItem: Codable, Sendable, Equatable, Identifiable {
    enum Kind: String, Codable, Sendable { case result, timer }
    struct Link: Codable, Sendable, Equatable, Hashable {
        let title: String
        let url: URL
    }
    var id = UUID()
    let kind: Kind
    let title: String
    let text: String
    let links: [Link]
    var date = Date()

    /// Peers are paired, not trusted blindly. Never open anything but https.
    var safeLinks: [Link] { links.filter { $0.url.scheme?.lowercased() == "https" } }
}

nonisolated enum PeerError: Error, Equatable {
    case badCode, badMessage
}

/// What the desk shows as a QR code or shares as a link.
nonisolated struct PairingOffer: Equatable, Sendable, Identifiable {
    var id: String { mailbox }
    /// Nil means the phones talk directly over the same Wi-Fi.
    let relay: URL?
    let mailbox: String
    let deskKey: Data
    let secret: Data
    let name: String

    var url: URL {
        var parts = URLComponents()
        parts.scheme = Brand.scheme
        parts.host = "pair"
        parts.queryItems = (relay.map { [.init(name: "v", value: "1"), .init(name: "r", value: $0.absoluteString)] } ?? [.init(name: "v", value: "2")]) + [
            .init(name: "m", value: mailbox), .init(name: "k", value: deskKey.base64URL),
            .init(name: "s", value: secret.base64URL), .init(name: "n", value: name)
        ]
        return parts.url!
    }

    init(relay: URL?, mailbox: String, deskKey: Data, secret: Data, name: String) {
        (self.relay, self.mailbox, self.deskKey, self.secret, self.name) = (relay, mailbox, deskKey, secret, name)
    }

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == Brand.scheme, url.host == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        let relay = value("r").flatMap(RelayAddress.parse)
        // Version 1 names a relay, version 2 has none.
        guard value("v") == (value("r") == nil ? "2" : "1"), (relay == nil) == (value("r") == nil),
              let mailbox = value("m"), mailbox.range(of: "^[A-Za-z0-9_-]{22}$", options: .regularExpression) != nil,
              let key = value("k").flatMap(Data.init(base64URL:)), key.count == 32,
              let secret = value("s").flatMap(Data.init(base64URL:)), secret.count == 32 else { return nil }
        self.init(relay: relay, mailbox: mailbox, deskKey: key, secret: secret, name: PeerName.clean(value("n") ?? ""))
    }

    /// Lets the companion into the mailbox without revealing the secret itself.
    static func joinToken(_ secret: Data) -> String {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), info: Data("heymac1 join".utf8), outputByteCount: 32)
            .withUnsafeBytes { Data($0) }.base64URL
    }
}

nonisolated enum PeerName {
    /// Names come from the other phone and end up in headings.
    static func clean(_ raw: String) -> String {
        let line = raw.components(separatedBy: .controlCharacters).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? "iPhone" : String(line.prefix(40))
    }
}

/// Plain http is only for servers on the same network, matching what iOS allows.
nonisolated enum RelayAddress {
    static func parse(_ text: String) -> URL? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = raw.range(of: "://") == nil
        guard !raw.isEmpty, var parts = URLComponents(string: bare ? "https://" + raw : raw),
              let host = parts.host?.lowercased(), !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, ["", "/"].contains(parts.path) else { return nil }
        if bare && isLocal(host) { parts.scheme = "http" }
        parts.scheme = parts.scheme?.lowercased()
        guard parts.scheme == "https" || (parts.scheme == "http" && isLocal(host)) else { return nil }
        parts.path = ""
        return parts.url
    }

    static func isLocal(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") || host == "[::1]" { return true }
        let numbers = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        if numbers.count == 4, !numbers.contains(nil) {
            switch (numbers[0]!, numbers[1]!) {
            case (127, _), (10, _), (192, 168), (172, 16...31), (169, 254), (100, 64...127): return true
            default: return false
            }
        }
        // A name without dots can only resolve on this network.
        return !host.contains(".") && !host.contains(":")
    }
}

/// Keys and counters of one pairing. X25519 plus the secret from the QR code
/// feed HKDF, so a relay that swaps public keys gets nowhere.
nonisolated struct PeerChannel: Codable, Sendable, Equatable {
    let role: PeerRole
    let mailbox: String
    private let sendKey: Data
    private let receiveKey: Data
    private(set) var sent: UInt64 = 0
    private(set) var received: UInt64 = 0

    init(role: PeerRole, mailbox: String, privateKey: Curve25519.KeyAgreement.PrivateKey, peerKey: Data, secret: Data) throws {
        let own = privateKey.publicKey.rawRepresentation
        guard let peer = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerKey),
              let shared = try? privateKey.sharedSecretFromKeyAgreement(with: peer) else { throw PeerError.badCode }
        let material = SymmetricKey(data: shared.withUnsafeBytes { Data($0) } + secret)
        let keys = role == .desk ? own + peerKey : peerKey + own
        func derive(_ sender: PeerRole) -> Data {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: material, salt: Data(mailbox.utf8),
                                   info: Data("heymac1 from \(sender.rawValue)".utf8) + keys, outputByteCount: 32)
                .withUnsafeBytes { Data($0) }
        }
        (self.role, self.mailbox) = (role, mailbox)
        (sendKey, receiveKey) = (derive(role), derive(role.other))
    }

    /// The same on both phones, for deriving more keys.
    var shared: Data { role == .desk ? sendKey + receiveKey : receiveKey + sendKey }

    private static func context(_ mailbox: String, _ sender: PeerRole, _ number: Data) -> Data {
        Data("heymac1|\(mailbox)|\(sender.rawValue)|".utf8) + number
    }

    mutating func seal(_ message: PeerMessage) throws -> String {
        sent += 1
        let number = withUnsafeBytes(of: sent.bigEndian) { Data($0) }
        let box = try ChaChaPoly.seal(JSONEncoder().encode(message), using: SymmetricKey(data: sendKey),
                                      authenticating: Self.context(mailbox, role, number))
        return (number + box.combined).base64URL
    }

    /// Nil means an authentic message this version doesn't know.
    mutating func open(_ text: String) throws -> PeerMessage? {
        guard let raw = Data(base64URL: text), raw.count > 36 else { throw PeerError.badMessage }
        let number = Data(raw.prefix(8))
        let count = number.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard count > received, let box = try? ChaChaPoly.SealedBox(combined: raw.dropFirst(8)),
              let plain = try? ChaChaPoly.open(box, using: SymmetricKey(data: receiveKey),
                                               authenticating: Self.context(mailbox, role.other, number))
        else { throw PeerError.badMessage }
        received = count
        return try? JSONDecoder().decode(PeerMessage.self, from: plain)
    }
}

nonisolated extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URL text: String) {
        guard text.range(of: "^[A-Za-z0-9_-]*$", options: .regularExpression) != nil else { return nil }
        let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
}
