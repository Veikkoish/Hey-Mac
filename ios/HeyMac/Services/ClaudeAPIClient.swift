import Foundation

/// Claude API client with streaming support
actor ClaudeAPIClient {
    private let apiKey: String
    private let baseURL = "https://api.anthropic.com/v1/messages"
    private let model: String

    init(apiKey: String, model: String = AppConfig.claudeModel) {
        self.apiKey = apiKey
        self.model = model
    }

    /// Send a message and stream the response
    func sendMessage(_ message: String, systemPrompt: String? = nil) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    var request = URLRequest(url: URL(string: baseURL)!)
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
                    request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

                    var body: [String: Any] = [
                        "model": model,
                        "max_tokens": 80,
                        "stream": true,
                        "messages": [
                            ["role": "user", "content": message]
                        ]
                    ]

                    if let systemPrompt = systemPrompt {
                        body["system"] = systemPrompt
                    }

                    request.httpBody = try JSONSerialization.data(withJSONObject: body)

                    let (bytes, response) = try await URLSession.shared.bytes(for: request)

                    guard let httpResponse = response as? HTTPURLResponse else {
                        throw ClaudeError.invalidResponse
                    }

                    guard httpResponse.statusCode == 200 else {
                        var errorBody = ""
                        for try await line in bytes.lines {
                            errorBody += line
                            if errorBody.count > 2000 { break }
                        }
                        throw ClaudeError.httpError(httpResponse.statusCode, errorBody)
                    }

                    var fullText = ""

                    for try await line in bytes.lines {
                        if line.hasPrefix("data: ") {
                            let jsonString = String(line.dropFirst(6))

                            if jsonString == "[DONE]" {
                                break
                            }

                            if let data = jsonString.data(using: .utf8),
                               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {

                                if let type = json["type"] as? String {
                                    if type == "content_block_delta",
                                       let delta = json["delta"] as? [String: Any],
                                       let text = delta["text"] as? String {
                                        fullText += text
                                        continuation.yield(.textDelta(text))
                                    } else if type == "message_stop" {
                                        continuation.yield(.complete(fullText))
                                    }
                                }
                            }
                        }
                    }

                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
}

enum StreamEvent {
    case textDelta(String)
    case complete(String)
}

enum ClaudeError: Error, LocalizedError {
    case invalidResponse
    case httpError(Int, String)
    case noAPIKey

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Invalid response from API"
        case .httpError(let code, let body):
            let detail = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty ? "HTTP error: \(code)" : "HTTP error: \(code) — \(detail)"
        case .noAPIKey:
            return "No API key configured — add ANTHROPIC_API_KEY to ios/.env"
        }
    }
}
