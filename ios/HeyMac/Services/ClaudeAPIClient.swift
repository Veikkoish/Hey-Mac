import Foundation

/// Claude Messages API client with optional tool use (agent loop runs in-app).
actor ClaudeAPIClient {
    private let apiKey: String
    private let baseURL = URL(string: "https://api.anthropic.com/v1/messages")!
    private let model: String
    private let maxToolRounds = 5

    #if DEBUG
    private var fixture: ServiceFixture?

    init(fixture: ServiceFixture) {
        self.apiKey = "fixture"
        self.model = AppConfig.claudeModel
        self.fixture = fixture
    }
    #endif

    init(apiKey: String, model: String = AppConfig.claudeModel) {
        self.apiKey = apiKey
        self.model = model
    }

    /// Send a user message. When `tools` is non-empty, Claude may request tool calls;
    /// `executeTool` runs them (name + JSON input string) until Claude returns text.
    func sendMessage(
        _ message: String,
        conversation: Conversation,
        mode: AnswerMode = .standard,
        placeRequest: Bool = false,
        systemPrompt: String? = nil,
        tools: [ClaudeTool] = [],
        executeTool: (@Sendable (String, String) async throws -> SearchResults)? = nil
    ) -> (events: AsyncThrowingStream<StreamEvent, Error>, producer: Task<Void, Never>) {
        let (events, continuation) = AsyncThrowingStream<StreamEvent, Error>.makeStream()
        let producer = Task {
            do {
                var messages: [[String: Any]] = conversation.messages
                messages.append(["role": "user", "content": try conversation.question(message)])
                var pages = conversation.pages
                var searches = 0
                var searchCache: [String: String] = [:]
                var selectedModel = mode == .deeper ? AppConfig.sonnetModel : model
                var advisorUsed = false
                var failed = false
                var notice: String {
                    if failed { return "I couldn't get a second opinion. " }
                    if mode == .assisted && !advisorUsed { return "No advisor was consulted. " }
                    return ""
                }

                for round in 0..<maxToolRounds {
                    try Task.checkCancellation()
                    // Offer the beta tool only on explicit research turns after evidence arrives.
                    let offer = mode == .assisted && !failed && !advisorUsed && Set(pages.map(\.url)).count >= 2
                        && (searches > 0 || message == AnswerMode.followUp)
                        && message.range(of: #"(?i)\b(compare|comparison|trade.?offs?|conflicting|weigh|choose|reconsider)\b"#,
                                         options: .regularExpression) != nil
                    let response: [String: Any]
                    do {
                        response = try await postMessage(messages: messages, systemPrompt: systemPrompt,
                            tools: tools, forceSearch: placeRequest && round == 0, model: selectedModel, offerAdvisor: offer, beta: offer || advisorUsed)
                    } catch {
                        try Task.checkCancellation()
                        guard offer || selectedModel != model else { throw error }
                        // Reuse completed tool results. Never retry a consultation or start the turn over.
                        failed = true
                        selectedModel = model
                        response = try await postMessage(messages: messages, systemPrompt: systemPrompt,
                            tools: tools, forceSearch: placeRequest && round == 0, model: model, offerAdvisor: false, beta: false)
                    }

                    try Task.checkCancellation()
                    let stopReason = response["stop_reason"] as? String ?? "end_turn"
                    let content = response["content"] as? [[String: Any]] ?? []
                    for block in content {
                        if block["type"] as? String == "server_tool_use", block["name"] as? String == "advisor" {
                            advisorUsed = true
                        }
                        if block["type"] as? String == "advisor_tool_result" {
                            advisorUsed = true
                            let result = block["content"] as? [String: Any]
                            if result?["type"] as? String == "advisor_tool_result_error" { failed = true }
                        }
                    }
                    if stopReason == "pause_turn" {
                        messages.append(["role": "assistant", "content": content])
                        continue
                    }
                    let toolUses = content.filter { ($0["type"] as? String) == "tool_use" }
                    // A server-side consultation can have an introductory text block.
                    let lastAdvice = content.lastIndex { $0["type"] as? String == "advisor_tool_result" }
                    let text = content.dropFirst(lastAdvice.map { $0 + 1 } ?? 0)
                        .compactMap { block -> String? in
                            guard (block["type"] as? String) == "text" else { return nil }
                            return block["text"] as? String
                        }
                        .joined()

                    if placeRequest && round == 0 && !toolUses.contains(where: { $0["name"] as? String == "search_web" }) {
                        continuation.yield(.complete("The place search didn't start. Please try again.", nil))
                        continuation.finish()
                        return
                    }
                    if stopReason == "tool_use", !toolUses.isEmpty {
                        if toolUses.count == 1, let final = toolUses.first, final["name"] as? String == "list_places",
                           tools.contains(where: { $0.name == "list_places" }), let input = final["input"] {
                            guard let places = try? Places(json: Self.jsonString(from: input), pages: pages) else {
                                continuation.yield(.complete(notice + "I couldn't verify the branch address. Which street and town?", nil))
                                continuation.finish()
                                return
                            }
                            continuation.yield(.complete(notice + places.speech, .places(places)))
                            continuation.finish()
                            return
                        }
                        if let final = toolUses.first(where: { $0["name"] as? String == "compare_products" }) {
                            guard toolUses.count == 1, tools.contains(where: { $0.name == "compare_products" }),
                                  let input = final["input"] else { throw ClaudeError.invalidResponse }
                            let comparison = try Comparison(json: Self.jsonString(from: input), pages: pages)
                            continuation.yield(.complete(notice + comparison.speech, .products(comparison)))
                            continuation.finish()
                            return
                        }
                        guard round + 1 < maxToolRounds, toolUses.count <= 6 - searches else {
                            throw ClaudeError.tooManyToolRounds
                        }
                        guard let executeTool else {
                            throw ClaudeError.toolExecutionUnavailable
                        }

                        // Echo the assistant tool_use turn, then append tool results.
                        messages.append(["role": "assistant", "content": content])

                        var toolResults: [[String: Any]] = []
                        for block in toolUses {
                            let id = block["id"] as? String ?? ""
                            let name = block["name"] as? String ?? ""
                            let input = block["input"] as? [String: Any] ?? [:]
                            let inputJSON = Self.jsonString(from: input)

                            continuation.yield(.toolCall(name: name, inputJSON: inputJSON))

                            let result: String
                            do {
                                try Task.checkCancellation()
                                let key = name + inputJSON
                                if let cached = searchCache[key] {
                                    result = cached
                                } else {
                                    searches += 1
                                    let batch = try await executeTool(name, inputJSON)
                                    if placeRequest && batch.pages.isEmpty {
                                        continuation.yield(.complete("Web search found no matching pages. Try a different area.", nil))
                                        continuation.finish()
                                        return
                                    }
                                    var lines = batch.answer.map { ["Answer: " + $0] } ?? []
                                    for page in batch.pages {
                                        pages.append(page)
                                        lines.append("Page \(pages.count): \(page.title) \(page.url)\n\(page.snippet)")
                                    }
                                    result = lines.isEmpty ? "No results found." : lines.joined(separator: "\n")
                                    searchCache[key] = result
                                }
                            } catch {
                                try Task.checkCancellation()
                                if placeRequest {
                                    continuation.yield(.complete("Web search failed. Please try again later.", nil))
                                    continuation.finish()
                                    return
                                }
                                result = "Search unavailable"
                            }

                            toolResults.append([
                                "type": "tool_result",
                                "tool_use_id": id,
                                "content": result,
                            ])
                        }

                        messages.append(["role": "user", "content": toolResults])
                        continue
                    }

                    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw ClaudeError.invalidResponse
                    }
                    #if DEBUG
                    if let fixture, ["partial", "stage"].contains(fixture.name) {
                        continuation.yield(.textDelta(String(text.prefix(5))))
                        await fixture.waitForRelease()
                        continuation.yield(.textDelta(String(text.dropFirst(5))))
                    } else {
                        continuation.yield(.textDelta(text))
                    }
                    #else
                    continuation.yield(.textDelta(text))
                    #endif
                    continuation.yield(.complete(notice + text, nil))
                    continuation.finish()
                    return
                }

                throw ClaudeError.tooManyToolRounds
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in producer.cancel() }
        return (events, producer)
    }

    private static func jsonString(from object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              let string = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return string
    }

    // MARK: - HTTP

    private func postMessage(
        messages: [[String: Any]],
        systemPrompt: String?,
        tools: [ClaudeTool],
        forceSearch: Bool, model: String, offerAdvisor: Bool, beta: Bool
    ) async throws -> [String: Any] {
        var request = URLRequest(url: baseURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.timeoutInterval = 60

        // Tool rounds need headroom for JSON; spoken answers stay short via the system prompt.
        let maxTokens = tools.isEmpty ? 120 : 768

        var body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "stream": false,
            "messages": messages,
        ]

        if let systemPrompt {
            body["system"] = systemPrompt
        }
        if forceSearch { body["tool_choice"] = ["type": "tool", "name": "search_web", "disable_parallel_tool_use": true] }
        var definitions = tools.map(\.dictionary)
        if beta { request.setValue("advisor-tool-2026-03-01", forHTTPHeaderField: "anthropic-beta") }
        if offerAdvisor {
            definitions.append(["type": "advisor_20260301", "name": "advisor", "model": AppConfig.sonnetModel,
                                "max_uses": 1, "max_tokens": 1024])
            body["system"] = (systemPrompt ?? "") + "\nConsult the advisor once for difficult trade-offs or conflicting evidence before deciding. Give only the final spoken answer."
        }
        if !definitions.isEmpty { body["tools"] = definitions }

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
            throw ClaudeError.invalidResponse
        }
        guard http.statusCode == 200 else {
            throw ClaudeError.httpError(http.statusCode)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ClaudeError.invalidResponse
        }
        return json
    }
}

// MARK: - Types

nonisolated struct ClaudeTool: @unchecked Sendable {
    let name: String
    let description: String
    let inputSchema: [String: Any]

    var dictionary: [String: Any] {
        [
            "name": name,
            "description": description,
            "input_schema": inputSchema,
        ]
    }

    static let listPlaces = ClaudeTool(
        name: "list_places",
        description: """
        Finish a place search alone. Use 1-3 distinct branches in spoken order, preferably official pages.
        Copy name and full numbered street address including town verbatim from the same numbered page.
        Optional hours must be a short exact schedule quote, never infer open now. Only copy a placeID
        explicitly identified as a Google place ID. Optional distance must be an exact quote like
        "500 m from Kallio" for a straight-line distance from the requested landmark, never travel time.
        If unclear ask a question instead.
        """,
        inputSchema: [
            "type": "object", "required": ["branches"],
            "properties": ["branches": [
                "type": "array", "minItems": 1, "maxItems": 3,
                "items": [
                    "type": "object", "required": ["name", "address", "page"],
                    "properties": ["name": ["type": "string"], "address": ["type": "string"],
                                   "distance": ["type": "string"], "hours": ["type": "string"], "placeID": ["type": "string"],
                                   "page": ["type": "integer"]]
                ] as [String: Any]
            ] as [String: Any]]
        ]
    )

    static let compareProducts = ClaudeTool(
        name: "compare_products",
        description: """
        Finish a product recommendation with 1–3 exact variants in spoken order. Call alone.
        Use numbered search pages only. page must be the direct product listing, sources are
        up to three additional supporting page numbers. detail is a short spoken fact or
        trade-off per product. recommendation names the pick and why. No URLs in text.
        """,
        inputSchema: [
            "type": "object",
            "required": ["products", "recommendation"],
            "properties": [
                "recommendation": ["type": "string"],
                "products": [
                    "type": "array", "minItems": 1, "maxItems": 3,
                    "items": [
                        "type": "object",
                        "required": ["title", "variant", "detail", "page", "sources"],
                        "properties": [
                            "title": ["type": "string"], "variant": ["type": "string"],
                            "detail": ["type": "string"], "page": ["type": "integer"],
                            "sources": ["type": "array", "items": ["type": "integer"]] as [String: Any]
                        ] as [String: Any]
                    ] as [String: Any]
                ] as [String: Any]
            ] as [String: Any]
        ]
    )

    static let searchWeb = ClaudeTool(
        name: "search_web",
        description: """
        Search the live web for current facts: news, scores, weather, prices, \
        schedules, or anything that may have changed recently. Prefer this over guessing.
        """,
        inputSchema: [
            "type": "object",
            "properties": [
                "query": [
                    "type": "string",
                    "description": "Focused search query",
                ] as [String: Any],
            ] as [String: Any],
            "required": ["query"],
        ]
    )
}

enum StreamEvent: Sendable {
    case textDelta(String)
    case toolCall(name: String, inputJSON: String)
    case complete(String, Research?)
}

enum ClaudeError: Error, LocalizedError {
    case invalidResponse
    case httpError(Int)
    case noAPIKey
    case toolExecutionUnavailable
    case tooManyToolRounds
    case unknownTool(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "I couldn’t verify that answer. Try again."
        case .httpError(let code):
            return "Reply unavailable (HTTP \(code))"
        case .noAPIKey:
            return "No API key configured — add ANTHROPIC_API_KEY to ios/.env"
        case .toolExecutionUnavailable:
            return "Claude requested a tool but none is configured"
        case .tooManyToolRounds:
            return "Too many tool rounds — giving up"
        case .unknownTool(let name):
            return "Unknown tool: \(name)"
        }
    }
}

#if DEBUG
/// Script the HTTP boundary only. The real clients still encode requests,
/// decode replies and run the tool loop. The UI test controls when data arrives.
actor ServiceFixture {
    let name: String
    private var released = false
    private var searches = 0
    private var waiting: CheckedContinuation<Void, Never>?

    init(name: String) { self.name = name }

    func release() {
        released = true
        waiting?.resume()
        waiting = nil
    }

    func waitForRelease() async {
        if !released { await withCheckedContinuation { waiting = $0 } }
    }

    private static func keyboardResult(page: Int) -> String {
        #"{"stop_reason":"tool_use","content":[{"type":"tool_use","id":"pick","name":"compare_products","input":{"products":[{"title":"Alpha","variant":"FI","page":2,"detail":"quieter","sources":[]},{"title":"Beta","variant":"FI","page":\#(page),"detail":"longer battery","sources":[]}],"recommendation":"Pick Alpha for quiet."}}]}"#
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard let url = request.url, let body = request.httpBody,
              let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        else { throw URLError(.badURL) }
        let payload: String
        switch name {
        case "places":
            if url.host == "api.tavily.com" {
                payload = #"{"results":[{"url":"https://shop.example/store","title":"Tool House","content":"Testikatu 2, Helsinki"}]}"#
            } else if (json["messages"] as? [Any])?.count == 1 {
                guard (json["tool_choice"] as? [String: Any])?["name"] as? String == "search_web" else { throw URLError(.badServerResponse) }
                payload = #"{"stop_reason":"tool_use","content":[{"type":"tool_use","id":"shop","name":"search_web","input":{"query":"hardware in Helsinki"}}]}"#
            } else {
                payload = #"{"stop_reason":"tool_use","content":[{"type":"tool_use","id":"places","name":"list_places","input":{"branches":[{"name":"Tool House","address":"Testikatu 2, Helsinki","page":1}]}}]}"#
            }
        case "products", "badPage", "delivery", "deeper", "assisted", "adviceError":
            if url.host == "api.tavily.com" {
                searches += 1
                guard searches == 1 else { throw URLError(.badServerResponse) }
                payload = #"{"results":[{"url":"https://shop.example/b","title":"Beta","content":"60 hours"},{"url":"http://shop.example/x"},{"url":"https://shop.example/a","title":"Alpha","content":"30 hours"}]}"#
                break
            }
            guard let messages = json["messages"] as? [[String: Any]] else { throw URLError(.badURL) }
            let question = messages.last?["content"] as? String
            let advisor = (json["tools"] as? [[String: Any]])?.first { $0["name"] as? String == "advisor" }
            let beta = request.value(forHTTPHeaderField: "anthropic-beta")
            if question?.hasSuffix("second one?") == true {
                guard json["model"] as? String == AppConfig.claudeModel, beta == nil, advisor == nil else { throw URLError(.badServerResponse) }
            } else if name == "deeper" {
                guard json["model"] as? String == AppConfig.sonnetModel, advisor == nil else { throw URLError(.badServerResponse) }
            } else if json["model"] as? String != AppConfig.claudeModel { throw URLError(.badServerResponse) }
            if messages.count == 1, question == "Compare keyboards" {
                guard advisor == nil, beta == nil else { throw URLError(.badServerResponse) }
                payload = #"{"stop_reason":"tool_use","content":[{"type":"tool_use","id":"keys","name":"search_web","input":{"query":"keyboards"}}]}"#
            } else if messages.count == 3, let results = messages.last?["content"] as? [[String: Any]],
                      let evidence = results.first?["content"] as? String, evidence.contains("Page 2: Alpha") {
                if name == "assisted" || name == "adviceError" {
                    guard advisor?["model"] as? String == AppConfig.sonnetModel, advisor?["max_uses"] as? Int == 1,
                          beta == "advisor-tool-2026-03-01" else { throw URLError(.badServerResponse) }
                    let type = name == "assisted" ? "advisor_result" : "advisor_tool_result_error"
                    payload = #"{"stop_reason":"pause_turn","content":[{"type":"server_tool_use","id":"a","name":"advisor","input":{}},{"type":"advisor_tool_result","tool_use_id":"a","content":{"type":"\#(type)"}}]}"#
                    break
                }
                payload = Self.keyboardResult(page: name == "badPage" ? 3 : 1)
            } else if messages.count == 4, name == "assisted" || name == "adviceError" {
                guard advisor == nil, beta != nil, searches == 1 else { throw URLError(.badServerResponse) }
                payload = Self.keyboardResult(page: name == "badPage" ? 3 : 1)
            } else if messages.count == 3, messages[1]["role"] as? String == "assistant",
                      let second = question?.split(separator: "\n").first(where: { $0.hasPrefix("Option 2, page 2,") }),
                      second.contains("Beta"), second.contains("60 hours"),
                      question?.hasSuffix("second one?") == true {
                payload = #"{"content":[{"type":"text","text":"Beta lasts longer."}]}"#
            } else if messages.count == 1, question == "which one?" {
                payload = #"{"content":[{"type":"text","text":"Which options?"}]}"#
            } else { throw URLError(.badServerResponse) }
        case "offline" where !released: throw URLError(.notConnectedToInternet)
        case "empty":
            payload = #"{"content":[]}"#
        case "offline":
            payload = #"{"content":[{"type":"text","text":"Back online."}]}"#
        case "stage":
            payload = #"{"content":[{"type":"text","text":"*whirrs and tilts screen*\n\nSunny in Helsinki."}]}"#
        case "partial":
            payload = #"{"content":[{"type":"text","text":"Sunny in Helsinki."}]}"#
        case "late" where url.host == "api.tavily.com":
            guard json["query"] as? String == "Helsinki" else { throw URLError(.badURL) }
            await waitForRelease()
            payload = #"{"answer":"Clear skies"}"#
        case "late":
            guard let messages = json["messages"] as? [[String: Any]] else { throw URLError(.badURL) }
            if messages.count == 1 {
                payload = #"{"stop_reason":"tool_use","content":[{"type":"tool_use","id":"weather","name":"search_web","input":{"query":"Helsinki"}}]}"#
            } else {
                guard let results = messages.last?["content"] as? [[String: Any]],
                      results.first?["content"] as? String == "Answer: Clear skies"
                else { throw URLError(.badServerResponse) }
                payload = #"{"content":[{"type":"text","text":"Clear skies."}]}"#
            }
        default: throw URLError(.unsupportedURL)
        }
        let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (Data(payload.utf8), http)
    }
}
#endif
