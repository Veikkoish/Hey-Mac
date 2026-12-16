import Foundation

/// Claude Messages API client with optional tool use (agent loop runs in-app).
actor ClaudeAPIClient {
    private let apiKey: String
    private let baseURL = URL(string: "https://api.anthropic.com/v1/messages")!
    private let model: String
    private let maxToolRounds = 3

    #if DEBUG
    private var fixture: ServiceFixture?

    init(fixture: ServiceFixture) {
        self.apiKey = "fixture"
        self.model = "fixture"
        self.fixture = fixture
    }
    #endif

    init(apiKey: String, model: String = "claude-haiku-4-5") {
        self.apiKey = apiKey
        self.model = model
    }

    /// Send a user message. When `tools` is non-empty, Claude may request tool calls;
    /// `executeTool` runs them (name + JSON input string) until Claude returns text.
    func sendMessage(
        _ message: String,
        systemPrompt: String? = nil,
        tools: [ClaudeTool] = [],
        executeTool: (@Sendable (String, String) async throws -> String)? = nil
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    var messages: [[String: Any]] = [
                        ["role": "user", "content": message]
                    ]

                    for _ in 0..<maxToolRounds {
                        let response = try await postMessage(
                            messages: messages,
                            systemPrompt: systemPrompt,
                            tools: tools,
                            stream: false
                        )

                        let stopReason = response["stop_reason"] as? String ?? "end_turn"
                        let content = response["content"] as? [[String: Any]] ?? []
                        let toolUses = content.filter { ($0["type"] as? String) == "tool_use" }
                        let text = content
                            .compactMap { block -> String? in
                                guard (block["type"] as? String) == "text" else { return nil }
                                return block["text"] as? String
                            }
                            .joined()

                        if stopReason == "tool_use", !toolUses.isEmpty {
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
                                    result = try await executeTool(name, inputJSON)
                                } catch {
                                    result = "Tool error: \(error.localizedDescription)"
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

                        // Final text turn.
                        if !text.isEmpty {
                            #if DEBUG
                            if let fixture, fixture.name == "partial" {
                                continuation.yield(.textDelta(String(text.prefix(5))))
                                await fixture.waitForRelease()
                                continuation.yield(.textDelta(String(text.dropFirst(5))))
                            } else {
                                continuation.yield(.textDelta(text))
                            }
                            #else
                            continuation.yield(.textDelta(text))
                            #endif
                        }
                        continuation.yield(.complete(text))
                        continuation.finish()
                        return
                    }

                    throw ClaudeError.tooManyToolRounds
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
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
        stream: Bool
    ) async throws -> [String: Any] {
        var request = URLRequest(url: baseURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.timeoutInterval = 60

        // Tool rounds need headroom for JSON; spoken answers stay short via the system prompt.
        let maxTokens = tools.isEmpty ? 80 : 256

        var body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "stream": stream,
            "messages": messages,
        ]

        if let systemPrompt {
            body["system"] = systemPrompt
        }
        if !tools.isEmpty {
            body["tools"] = tools.map(\.dictionary)
        }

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
            let errorBody = String(data: data, encoding: .utf8) ?? ""
            throw ClaudeError.httpError(http.statusCode, errorBody)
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
    case complete(String)
}

enum ClaudeError: Error, LocalizedError {
    case invalidResponse
    case httpError(Int, String)
    case noAPIKey
    case toolExecutionUnavailable
    case tooManyToolRounds
    case unknownTool(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Invalid response from API"
        case .httpError(let code, let body):
            let detail = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty ? "HTTP error: \(code)" : "HTTP error: \(code) — \(detail)"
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

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard let url = request.url, let body = request.httpBody,
              let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        else { throw URLError(.badURL) }
        let payload: String
        switch name {
        case "offline": throw URLError(.notConnectedToInternet)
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
