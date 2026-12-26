import Foundation

enum AppConfig {
    nonisolated static let sonnetModel = "claude-sonnet-5-6"
    /// Quick answers, and the only one that still accepts a forced search.
    nonisolated static let claudeModel = "claude-haiku-5-5"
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
