import Foundation

/// App configuration loaded from Secrets.plist (generated from ios/.env).
enum AppConfig {
    /// Claude Haiku 4.5 alias — see https://docs.anthropic.com/en/docs/about-claude/models
    static let claudeModel = "claude-haiku-4-5"

    static var anthropicAPIKey: String {
        secret("ANTHROPIC_API_KEY")
    }

    static var openAIAPIKey: String {
        secret("OPENAI_API_KEY")
    }

    static var hasAPIKey: Bool {
        !anthropicAPIKey.isEmpty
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
