import Foundation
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
    /// What the companion shows. Links stay separate from the text there.
    let item: DeskItem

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
                      link: branch.directions, title: "Directions to " + branch.name, text: branch.summary)
        }
    }

    init?(comparison: Comparison, selection: String) {
        let items = comparison.products
        let index: Int
        switch selection {
        case "both" where items.count == 2, "all", "them", "results", "links", "comparison":
            let picks = items.filter { comparison.recommendation.localizedCaseInsensitiveContains($0.title) }
            let main = picks.count == 1 ? picks[0] : items[0]
            self.init(body: comparison.phoneSummary, link: main.id, title: main.name,
                      item: DeskItem(kind: .result, title: items.map(\.name).joined(separator: " and "),
                                     text: ([comparison.recommendation] + items.map { "\($0.name): \($0.detail)" }).joined(separator: "\n"),
                                     links: items.map { .init(title: $0.name, url: $0.id) }))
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
        let pick = items[index]
        self.init(body: "\(pick.name) — \(pick.detail)\n\(pick.name) \(pick.id.absoluteString)",
                  link: pick.id, title: pick.name, text: pick.detail)
    }

    private init(body: String, link: URL, title: String, item: DeskItem) {
        (self.body, self.link, self.title, self.item) = (body, link, title, item)
    }

    init(body: String, link: URL, title: String, text: String) {
        self.init(body: body, link: link, title: title, item: DeskItem(kind: .result, title: title, text: text, links: [.init(title: title, url: link)]))
    }
}

enum PhoneOutcome { case sent, queued, waiting, failed }

/// One way to reach the user's everyday phone.
protocol PhoneSender {
    var isReady: Bool { get }
    func send(_ note: PhoneNote) async -> PhoneOutcome
}

/// Sends a chosen result to the phone once. Nothing leaves without a request.
final class PhoneDelivery {
    private var recent: [SHA256.Digest: Date] = [:]
    private let senders: [any PhoneSender]

    init(senders: [any PhoneSender]) { self.senders = senders }

    var isReady: Bool { senders.contains { $0.isReady } }

    func send(_ note: PhoneNote) async -> String {
        guard note.body.contains(note.link.absoluteString), !note.title.isEmpty,
              note.body.unicodeScalars.count <= 1024, note.link.absoluteString.count <= 512,
              note.link.scheme == "https" else { return "I couldn't send those links intact. Try a smaller selection." }
        guard let sender = senders.first(where: { $0.isReady }) else { return "No iPhone is paired yet, so I didn't send it." }
        recent = recent.filter { $0.value.timeIntervalSinceNow > -120 }
        let digest = SHA256.hash(data: Data(note.body.utf8))
        guard recent[digest] == nil else { return "I already sent that. Check your phone." }
        recent[digest] = Date()
        switch await sender.send(note) {
        case .sent: return "It's on its way to your phone."
        case .queued: return "I can't reach your phone right now. I'll send it as soon as I can."
        case .waiting: return "It's waiting for you. Open \(Brand.name) on your phone to get it."
        case .failed: return "I couldn't confirm that it arrived. Check your phone before retrying."
        }
    }
}
