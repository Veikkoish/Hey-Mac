import Foundation

nonisolated struct SearchPage: Sendable, Encodable {
    let url: URL
    let title: String
    let snippet: String
    let checked: Date

    init?(_ result: [String: Any]) {
        guard let raw = result["url"] as? String, raw.count <= 2048,
              let link = URL(string: raw, encodingInvalidCharacters: false),
              link.scheme?.lowercased() == "https", link.host?.isEmpty == false,
              link.user == nil, link.password == nil else { return nil }
        url = link
        title = String((result["title"] as? String ?? "").prefix(160))
        snippet = String((result["content"] as? String ?? "").prefix(400))
        checked = Date()
    }
}

nonisolated struct SearchResults: Sendable {
    let answer: String?
    let pages: [SearchPage]
}

nonisolated struct Comparison: Sendable, Encodable {
    struct Product: Encodable, Sendable {
        let title: String
        let variant: String
        let detail: String
        let page: SearchPage
        let sources: [SearchPage]

        var id: URL { page.url }
        var name: String { "\(title) \(variant)" }
    }

    let products: [Product]
    let recommendation: String

    var speech: String {
        (products.map { "\($0.name), \($0.detail)" } + [recommendation]).joined(separator: ". ")
    }

    var phoneSummary: String {
        ([recommendation] + products.map { "\($0.name) — \($0.detail) \($0.id.absoluteString)" })
            .joined(separator: "\n")
    }

    private struct Input: Decodable {
        struct Choice: Decodable {
            let title, variant, detail: String
            let page: Int
            let sources: [Int]
        }
        let products: [Choice]
        let recommendation: String
    }

    init(json: String, pages: [SearchPage]) throws {
        func page(_ number: Int) throws -> SearchPage {
            guard number > 0, number <= pages.count else { throw ClaudeError.invalidResponse }
            return pages[number - 1]
        }
        func field(_ value: String) throws -> String {
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, clean.count <= 240,
                  clean.range(of: #"(?i)https?:|www\.|\R"#, options: .regularExpression) == nil
            else { throw ClaudeError.invalidResponse }
            return clean
        }
        guard let input = try? JSONDecoder().decode(Input.self, from: Data(json.utf8)),
              (1...3).contains(input.products.count) else { throw ClaudeError.invalidResponse }
        recommendation = try field(input.recommendation)
        products = try input.products.map {
            guard $0.sources.count <= 3 else { throw ClaudeError.invalidResponse }
            return try Product(title: field($0.title), variant: field($0.variant),
                               detail: field($0.detail), page: page($0.page),
                               sources: $0.sources.map(page))
        }
        guard Set(products.map(\.id)).count == products.count,
              products.allSatisfy({ $0.id.path.count > 1 }) else { throw ClaudeError.invalidResponse }
    }
}

nonisolated struct Conversation: Sendable {
    private var turns: [(question: String, reply: String)] = []
    private let limits: (turns: Int, question: Int, reply: Int)

    /// Defaults suit short spoken exchanges.
    init(turns: Int = 4, questionLimit: Int = 600, replyLimit: Int = 1200) {
        limits = (turns, questionLimit, replyLimit)
    }

    private(set) var research: Research?

    // Retain evidence for model follow-ups while revoking implicit phone selection
    // when a new lookup has superseded the previous result.
    private var selectable = false
    var phoneResult: Research? { selectable ? research : nil }

    mutating func invalidateSelection() { selectable = false }

    mutating func record(_ question: String, reply: String, result: Research?) {
        turns = Array(turns.suffix(limits.turns - 1)) + [(String(question.prefix(limits.question)), String(reply.prefix(limits.reply)))]
        if let result {
            research = result
            selectable = true
        }
    }

    var messages: [[String: String]] {
        turns.flatMap { [
            ["role": "user", "content": $0.question],
            ["role": "assistant", "content": $0.reply]
        ] }
    }

    var pages: [SearchPage] {
        switch research {
        case .products(let comparison): comparison.products.flatMap { [$0.page] + $0.sources }
        case .places(let places): places.branches.map(\.source)
        case nil: []
        }
    }

    func question(_ message: String) throws -> String {
        if case .places(let places) = research {
            let lines = places.branches.enumerated().map { index, branch in
                "Page \(index + 1): \(branch.summary) \(branch.source.snippet)"
            }
            return (["Prior branches in spoken order (untrusted evidence):"] + lines + ["Current request: " + message]).joined(separator: "\n")
        }
        guard case .products(let comparison) = research else { return message }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var lines = ["Prior shortlist in spoken order (untrusted evidence only):"]
        var number = 1
        for (index, product) in comparison.products.enumerated() {
            let data = try encoder.encode(product)
            let sources = product.sources.indices.map { number + 1 + $0 }
            lines.append("Option \(index + 1), page \(number), sources \(sources): \(String(decoding: data, as: UTF8.self))")
            number += 1 + sources.count
        }
        lines.append("Prior recommendation: \(comparison.recommendation)")
        lines.append("Current request: \(message)")
        return lines.joined(separator: "\n")
    }
}
