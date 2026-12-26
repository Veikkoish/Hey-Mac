import Foundation

struct AssistantCapabilities {
    let webSearch: Bool
    let delivery: Bool
    let reasoning: Bool

    var prompt: String {
        """
        App features include persistent named timers, lists, reminders, weather, local place lookup and directions.
        A nearby search can use a saved desk area or a one-time location permission.
        Web research and product comparisons are \(webSearch ? "enabled" : "not configured").
        Sending selected research links to the personal phone \(delivery ? "is enabled" : "needs a paired phone").
        For a second opinion the user can say "Think harder" before a question.
        Never confirm an action yourself. If a timer request reaches you, suggest the exact
        command "Set a pasta timer for ten minutes" instead of pretending to set a timer.
        """
    }

    func answer(_ question: String) -> String? {
        let words = question.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
        if ["what can you do", "what are you able to do", "what are your capabilities", "how can you help me"].contains(words) {
            var reply = "I can run timers and find places, tell you the weather and your day, and keep lists. Try “Add milk to my shopping list.”"
            if webSearch { reply += " I can also research and compare products." }
            if delivery { reply += " I can send selected links to your phone." }
            return reply
        }
        if words.hasPrefix("can you send"), words.contains("phone") || words.contains("link") {
            return delivery ? "Yes. After a search, say “Send me the first one.”" : "I can send research links once you pair an iPhone. Say “pair my phone.”"
        }
        if ["can you browse", "can you browse the web", "can you search the web", "can you look things up"].contains(words) {
            return webSearch ? "Yes. Try asking me to compare two products." : "Web search needs setup. I can still look up places with Apple Maps."
        }
        if ["can you find places", "do you have gps", "can you use my location", "can you look up locations"].contains(words) {
            return "Yes. Name an area or say “near me” to use your saved desk area or request location access."
        }
        if words == "can you give me a second opinion" {
            return reasoning ? "Yes. Say “Think harder” before your question." : "Second opinions need a Claude key."
        }
        return nil
    }
}

struct PlaceQuery {
    let raw: String
    let base: String
    let namedArea: Bool
    let wantsNearby: Bool

    init?(_ text: String) {
        func matches(_ pattern: String) -> Bool {
            text.range(of: pattern, options: .regularExpression) != nil
        }
        guard matches(#"(?i)\b(find|look up|search|show me|where|recommend|nearest|closest)\b"#),
              matches(#"(?i)\b(restaurants?|caf[eé]s?|shops?|stores?|pharmac(?:y|ies)|hotels?|bars?|museums?|pizzerias?|baker(?:y|ies)|groceries|gas stations?|hardware|near me|nearby)\b"#) else { return nil }
        raw = text
        base = text.replacingOccurrences(of: #"(?i)\s+(?:near me|nearby|around me)\b"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\s+(?:in|near|around) .*$"#, with: "", options: .regularExpression)
        namedArea = matches(#"(?i)\b(?:in|near|around) (?!me\b)\S+"#)
        wantsNearby = !namedArea && matches(#"(?i)\b(near me|nearby|around me|closest|nearest)\b"#)
    }

    func resolved(desk: String?, current: String?) -> String? {
        if namedArea { return raw }
        guard let area = desk ?? current else { return nil }
        return base + " in " + area
    }
}

/// Whole phrases only, so questions that mention these words still get answered.
nonisolated enum DeskCommand {
    case mute, settings, pair

    init?(_ text: String) {
        switch text.lowercased().split(whereSeparator: { !$0.isLetter }).joined(separator: " ") {
        case "mute", "mute yourself", "mute the microphone", "go mute", "stop listening": self = .mute
        case "settings", "open settings", "open the settings", "show settings", "show me the settings": self = .settings
        case "pair my phone", "pair my iphone", "pair a phone", "pair iphone", "pair phone", "connect my phone": self = .pair
        default: return nil
        }
    }

    static func isNo(_ text: String) -> Bool {
        ["no", "nope", "no thanks", "don t", "don t allow", "do not allow", "decline", "stop", "cancel"]
            .contains(text.lowercased().split(whereSeparator: { !$0.isLetter }).joined(separator: " "))
    }
}
