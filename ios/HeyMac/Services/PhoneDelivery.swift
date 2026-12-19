import Foundation
import Security
import CryptoKit

struct PhoneRequest {
    let question: String?
    let selection: String

    init?(_ text: String) {
        let words = text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
        let command = words.replacingOccurrences(of: #"^(please |can you |could you )"#, with: "", options: .regularExpression)
        if command.hasPrefix("send ") {
            question = nil
            selection = String(command.dropFirst(5))
                .replacingOccurrences(of: #"^(me )?(the )?"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"( to my phone| to me| please)$"#, with: "", options: .regularExpression)
        } else if let suffix = words.range(of: #" and (please )?send (me (both|them|that|the results|the links|directions)|directions|it to my phone|them to my phone)$"#, options: .regularExpression),
                  words.range(of: #"^(compare|find|research|look up) "#, options: .regularExpression) != nil {
            question = String(text.prefix(words.distance(from: words.startIndex, to: suffix.lowerBound)))
            if words.hasSuffix("it to my phone") || words.hasSuffix("me that") { selection = "that" }
            else if words.hasSuffix("both") { selection = "both" }
            else if words.hasSuffix("directions") { selection = "directions" }
            else { selection = "all" }
        } else { return nil }
    }
}

struct PhoneNote {
    let body: String
    let link: URL
    let title: String

    init?(research: Research, selection: String) {
        switch research {
        case .products(let comparison):
            self.init(comparison: comparison, selection: selection)
        case .places(let places):
            let target = selection.replacingOccurrences(of: #"^directions to (the )?"#, with: "", options: .regularExpression)
            let items = places.branches
            let index: Int
            switch target {
            case "directions", "that", "it", "there", "all":
                guard items.count == 1 else { return nil }
                index = 0
            case "closest", "closest one", "nearest", "nearest one":
                guard let closest = places.closest else { return nil }
                index = closest
            case "first", "first one": index = 0
            case "second", "second one": index = 1
            case "third", "third one": index = 2
            default:
                let matches = items.indices.filter { items[$0].name.lowercased() == target }
                guard matches.count == 1 else { return nil }
                index = matches[0]
            }
            guard items.indices.contains(index) else { return nil }
            let branch = items[index]
            self.init(body: "Directions to " + branch.summary + "\n" + branch.directions.absoluteString,
                      link: branch.directions, title: "Directions to " + branch.name)
        }
    }

    init?(comparison: Comparison, selection: String) {
        let items = comparison.products
        let index: Int
        switch selection {
        case "both" where items.count == 2, "all", "them", "results", "links", "comparison":
            body = comparison.phoneSummary
            let picks = items.filter { comparison.recommendation.localizedCaseInsensitiveContains($0.title) }
            let main = picks.count == 1 ? picks[0] : items[0]
            link = main.id
            title = main.name
            return
        case "that" where items.count == 1, "it" where items.count == 1, "first", "first one": index = 0
        case "second", "second one": index = 1
        case "third", "third one": index = 2
        default:
            let matches = items.indices.filter { [items[$0].title.lowercased(), items[$0].name.lowercased()].contains(selection) }
            guard matches.count == 1 else { return nil }
            index = matches[0]
        }
        guard items.indices.contains(index) else { return nil }
        let item = items[index]
        title = item.name
        link = item.id
        body = "\(item.name) — \(item.detail)\n\(item.name) \(link.absoluteString)"
    }

    init(body: String, link: URL, title: String) {
        self.body = body
        self.link = link
        self.title = title
    }
}

final class PhoneDelivery {
    private var recent: [SHA256.Digest: Date] = [:]

    func send(_ note: PhoneNote) async -> String {
        guard note.body.contains(note.link.absoluteString), !note.title.isEmpty,
              note.body.unicodeScalars.count <= 1024, note.link.absoluteString.count <= 512,
              note.link.scheme == "https" else { return "I couldn't send those links intact. Try a smaller selection." }
        recent = recent.filter { $0.value.timeIntervalSinceNow > -120 }
        let digest = SHA256.hash(data: Data(note.body.utf8))
        guard recent[digest] == nil else { return "I already tried that recently. Check your phone." }
        let fields = ["message": note.body, "url": note.link.absoluteString,
                      "url_title": String(note.title.unicodeScalars.prefix(100))]
        recent[digest] = Date()
        do {
            let result: (Data, Int)
            #if targetEnvironment(simulator)
            guard ProcessInfo.processInfo.environment["HEYMAC_UI_TEST"] != nil else {
                return "Phone delivery is disabled on the simulator."
            }
            _ = try JSONSerialization.data(withJSONObject: fields)
            result = (Data(#"{"status":1}"#.utf8), 200)
            #else
            guard ProcessInfo.processInfo.environment["HEYMAC_UI_TEST"] == nil,
                  let credentials = Self.credentials() else {
                recent[digest] = nil
                return "Phone delivery isn't configured."
            }
            var request = URLRequest(url: URL(string: "https://api.pushover.net/1/messages.json")!, timeoutInterval: 10)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: fields.merging(credentials) { a, _ in a })
            let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            let (data, response) = try await session.data(for: request)
            result = (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
            #endif
            struct Receipt: Decodable { let status: Int }
            if result.1 == 200, try JSONDecoder().decode(Receipt.self, from: result.0).status == 1 {
                return "Pushover accepted the request."
            }
        } catch {}
        return "I couldn't confirm acceptance. Check your phone before retrying."
    }

    // Provision once through a private Debug launch. Never bundle these keys.
    static func credentials() -> [String: String]? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Veikko.HeyMac.pushover", kSecAttrAccount as String: "personal"]
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if let token = env["PUSHOVER_APP_TOKEN"], let user = env["PUSHOVER_USER_KEY"],
           !token.isEmpty, !user.isEmpty,
           let data = try? JSONEncoder().encode(["token": token, "user": user]) {
            let values: [String: Any] = [kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
            let status = SecItemAdd(query.merging(values) { a, _ in a } as CFDictionary, nil)
            if status == errSecDuplicateItem {
                guard SecItemUpdate(query as CFDictionary, values as CFDictionary) == errSecSuccess else { return nil }
            } else if status != errSecSuccess { return nil }
        }
        #endif
        var item: CFTypeRef?
        var read = query
        read[kSecReturnData as String] = true
        guard SecItemCopyMatching(read as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode([String: String].self, from: data)
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}
