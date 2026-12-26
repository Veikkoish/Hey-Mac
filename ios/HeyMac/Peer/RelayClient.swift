import Foundation

nonisolated enum RelayError: Error, Equatable {
    /// The mailbox is gone: the other phone unpaired, or it expired.
    case ended
    case expiredCode, usedCode, wrongCode
    case notPaired, busy, unreachable
    /// Direct pairing: no desk answered on this Wi-Fi, or iOS blocks the local network.
    case noDesk, localNetworkOff
}

/// The relay's small HTTP interface. Everything it carries is already sealed.
nonisolated struct RelayClient: Sendable {
    let base: URL

    struct Mailbox: Decodable, Sendable { let id, token: String; let expires: Double }
    struct Entry: Decodable, Sendable { let n: Int; let at: Double; let hello, data: String? }
    struct Batch: Decodable, Sendable { let messages: [Entry]; let paired, peerOnline: Bool }
    private struct Access: Decodable { let token: String }
    private struct Handle: Decodable { let handle: String }
    private struct Info: Decodable { let push: String? }
    private struct Failure: Decodable { let error: String }
    private struct Empty: Decodable {}

    // Redirects could carry an access token to another host.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
    private static let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)

    private func call<T: Decodable>(_ method: String, _ path: String, at host: URL? = nil, token: String? = nil,
                                    body: [String: String]? = nil, timeout: TimeInterval = 15) async throws -> T {
        guard let url = URL(string: path, relativeTo: host ?? base) else { throw RelayError.unreachable }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await Self.session.data(for: request) } catch {
            try Task.checkCancellation()
            throw RelayError.unreachable
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            // A captive portal or a proxy can answer 404 too. Only the relay's own words end a pairing.
            switch (try? JSONDecoder().decode(Failure.self, from: data))?.error {
            case "no_mailbox": throw RelayError.ended
            case "code_expired": throw RelayError.expiredCode
            case "already_paired": throw RelayError.usedCode
            case "wrong_code": throw RelayError.wrongCode
            case "not_paired": throw RelayError.notPaired
            case "slow_down", "queue_full": throw RelayError.busy
            default: throw RelayError.unreachable
            }
        }
        guard let value = try? JSONDecoder().decode(T.self, from: data) else { throw RelayError.unreachable }
        return value
    }

    func create(join: String) async throws -> Mailbox { try await call("POST", "/v1/mailboxes", body: ["join": join]) }

    func join(_ id: String, token: String, hello: String) async throws -> String {
        let access: Access = try await call("POST", "/v1/mailboxes/\(id)/join", body: ["token": token, "hello": hello])
        return access.token
    }

    func send(_ id: String, token: String, data: String, notify: String?) async throws {
        var body = ["data": data]
        body["notify"] = notify
        let _: Empty = try await call("POST", "/v1/mailboxes/\(id)/messages", token: token, body: body)
    }

    func poll(_ id: String, token: String, after: Int, wait: Int) async throws -> Batch {
        try await call("GET", "/v1/mailboxes/\(id)/messages?after=\(after)&wait=\(wait)", token: token, timeout: TimeInterval(wait + 15))
    }

    func remove(_ id: String, token: String) async throws {
        do { let _: Empty = try await call("DELETE", "/v1/mailboxes/\(id)", token: token, timeout: 8) } catch RelayError.ended {}
    }

    /// Registers this phone for pushes. False means the relay has no push at all.
    func registerPush(_ id: String, token: String, device: String, environment: String) async throws -> Bool {
        let info: Info = try await call("GET", "/v1/info")
        guard let push = info.push else { return false }
        guard let gateway = push == "here" ? base : RelayAddress.parse(push) else { return false }
        let sealed: Handle = try await call("POST", "/v1/push/register", at: gateway, body: ["token": device, "environment": environment])
        let _: Empty = try await call("PUT", "/v1/mailboxes/\(id)/push", token: token, body: ["handle": sealed.handle])
        return true
    }

    func stopPush(_ id: String, token: String) async throws {
        let _: Empty = try await call("DELETE", "/v1/mailboxes/\(id)/push", token: token)
    }
}
