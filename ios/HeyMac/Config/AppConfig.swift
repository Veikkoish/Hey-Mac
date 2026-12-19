import Foundation

/// App configuration loaded from Secrets.plist (generated from ios/.env).
enum AppConfig {
    nonisolated static let sonnetModel = "claude-sonnet-4-6"
    nonisolated static let claudeModel = "claude-haiku-4-5"

    static var anthropicAPIKey: String {
        secret("ANTHROPIC_API_KEY")
    }

    static var openAIAPIKey: String {
        secret("OPENAI_API_KEY")
    }

    /// Tavily Search — enables Claude's `search_web` tool. https://app.tavily.com
    static var tavilyAPIKey: String {
        secret("TAVILY_API_KEY")
    }

    static var hasAPIKey: Bool {
        !anthropicAPIKey.isEmpty
    }

    static var hasWebSearch: Bool {
        !tavilyAPIKey.isEmpty
    }

    private static func secret(_ key: String) -> String {
        guard
            let url = Bundle.main.url(forResource: "Secrets", withExtension: "plist"),
            let dict = NSDictionary(contentsOf: url),
            let value = dict[key] as? String
        else {
            return ""
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

nonisolated enum AnswerMode: Sendable {
    case standard, deeper, assisted

    static let followUp = "Reconsider my last question using the evidence and constraints."

    static func parse(_ utterance: String) -> (mode: AnswerMode, question: String) {
        for (phrase, mode) in [("think harder", AnswerMode.deeper), ("get a second opinion", .deeper),
                               ("consult an advisor", .assisted)] {
            let pattern = "^(?:please )?" + phrase + #"(?:\s+(?:on|about|and))?(?:[,.?!: ]+|$)"#
            if let range = utterance.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                let question = String(utterance[range.upperBound...])
                return (mode, question.isEmpty ? followUp : question)
            }
        }
        return (.standard, utterance)
    }
}
