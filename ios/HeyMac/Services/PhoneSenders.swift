import Foundation

/// The paired companion.
struct PairedPhone: PhoneSender {
    let link: PeerLink
    var isReady: Bool { link.isPaired }

    func send(_ note: PhoneNote) async -> PhoneOutcome {
        switch await link.send(.item(note.item)) {
        case .sent: .sent
        case .queued: link.isDirect ? .waiting : .queued
        case .notPaired: .failed
        }
    }
}

#if DEBUG
/// Accepts everything and sends nothing.
struct MockPhone: PhoneSender {
    let isReady = true
    func send(_ note: PhoneNote) async -> PhoneOutcome { .sent }
}

/// Personal setup from before pairing. Debug builds on a real iPhone only.
struct PushoverPhone: PhoneSender {
    private let vault = KeychainVault(service: "Veikko.HeyMac.pushover")

    // Provision once through a private Debug launch. Never bundle these keys.
    private var credentials: [String: String]? {
        #if targetEnvironment(simulator)
        return nil
        #else
        let env = Launch.environment
        if let token = env["PUSHOVER_APP_TOKEN"], let user = env["PUSHOVER_USER_KEY"], !token.isEmpty, !user.isEmpty {
            vault.write("personal", try? JSONEncoder().encode(["token": token, "user": user]))
        }
        return vault.read("personal").flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
        #endif
    }

    var isReady: Bool { credentials != nil }

    func send(_ note: PhoneNote) async -> PhoneOutcome {
        guard let credentials else { return .failed }
        let fields = ["message": note.body, "url": note.link.absoluteString, "url_title": String(note.title.unicodeScalars.prefix(100))]
        var request = URLRequest(url: URL(string: "https://api.pushover.net/1/messages.json")!, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: fields.merging(credentials) { a, _ in a })
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        struct Receipt: Decodable { let status: Int }
        guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
              (try? JSONDecoder().decode(Receipt.self, from: data))?.status == 1 else { return .failed }
        return .sent
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}
#endif
