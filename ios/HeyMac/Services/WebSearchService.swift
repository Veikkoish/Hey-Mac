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

    /// Run a search and return bounded evidence for the current tool round.
    func search(query: String) async throws -> SearchResults {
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
            throw WebSearchError.httpError(http.statusCode)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WebSearchError.invalidResponse
        }

        let results = json["results"] as? [[String: Any]] ?? []
        return SearchResults(answer: (json["answer"] as? String).map { String($0.prefix(600)) },
                             pages: results.prefix(5).compactMap(SearchPage.init))
    }
}

enum WebSearchError: Error, LocalizedError {
    case emptyQuery
    case noAPIKey
    case invalidResponse
    case httpError(Int)

    var errorDescription: String? {
        switch self {
        case .emptyQuery:
            return "Empty search query"
        case .noAPIKey:
            return "Add TAVILY_API_KEY to ios/.env, then rebuild"
        case .invalidResponse:
            return "Invalid search response"
        case .httpError(let code):
            return "Search unavailable (HTTP \(code))"
        }
    }
}
