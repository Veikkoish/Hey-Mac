import Foundation

/// Thin Tavily Search client. The app executes search; Claude decides when to call it.
actor WebSearchService {
    private let apiKey: String
    private let endpoint = URL(string: "https://api.tavily.com/search")!

    #if DEBUG
    private var fixture: ServiceFixture?

    init(fixture: ServiceFixture) {
        self.apiKey = "fixture"
        self.fixture = fixture
    }
    #endif

    init(apiKey: String) {
        self.apiKey = apiKey
    }

    var isConfigured: Bool { !apiKey.isEmpty }

    /// Run a search and return a compact, LLM-friendly summary string.
    func search(query: String) async throws -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw WebSearchError.emptyQuery
        }
        guard isConfigured else {
            throw WebSearchError.noAPIKey
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20

        let body: [String: Any] = [
            "query": trimmed,
            "search_depth": "basic",
            "max_results": 5,
            "include_answer": true,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response): (Data, URLResponse)
        #if DEBUG
        if let fixture {
            (data, response) = try await fixture.data(for: request)
        } else {
            (data, response) = try await URLSession.shared.data(for: request)
        }
        #else
        (data, response) = try await URLSession.shared.data(for: request)
        #endif
        guard let http = response as? HTTPURLResponse else {
            throw WebSearchError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = String(data: data, encoding: .utf8) ?? ""
            throw WebSearchError.httpError(http.statusCode, detail)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WebSearchError.invalidResponse
        }

        return formatResults(json)
    }

    private func formatResults(_ json: [String: Any]) -> String {
        var lines: [String] = []

        if let answer = json["answer"] as? String, !answer.isEmpty {
            lines.append("Answer: \(answer)")
        }

        if let results = json["results"] as? [[String: Any]] {
            for (index, item) in results.prefix(5).enumerated() {
                let title = item["title"] as? String ?? "Untitled"
                let url = item["url"] as? String ?? ""
                let content = item["content"] as? String ?? ""
                let snippet = content
                    .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let clipped = snippet.count > 280 ? String(snippet.prefix(280)) + "…" : snippet

                var block = "\(index + 1). \(title)"
                if !url.isEmpty { block += "\n   \(url)" }
                if !clipped.isEmpty { block += "\n   \(clipped)" }
                lines.append(block)
            }
        }

        if lines.isEmpty {
            return "No results found."
        }
        return lines.joined(separator: "\n\n")
    }
}

enum WebSearchError: Error, LocalizedError {
    case emptyQuery
    case noAPIKey
    case invalidResponse
    case httpError(Int, String)

    var errorDescription: String? {
        switch self {
        case .emptyQuery:
            return "Empty search query"
        case .noAPIKey:
            return "Add TAVILY_API_KEY to ios/.env, then rebuild"
        case .invalidResponse:
            return "Invalid search response"
        case .httpError(let code, let body):
            let detail = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty ? "Search HTTP error: \(code)" : "Search HTTP error: \(code) — \(detail)"
        }
    }
}
