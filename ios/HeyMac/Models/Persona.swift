import Foundation

/// Hey Mac's own words. The guide is docs/CHARACTER.md. Spoken lines stay short,
/// change from day to day, and never wait on a network.
nonisolated enum Persona {
    /// The voice every brain is asked to use.
    static let voice = """
    You are \(Brand.name), a small computer with a face who lives on a desk. You have been here a while and you like it.
    Dry, warm and quick. You notice small absurd things and mention at most one. Understatement beats jokes.
    You have opinions about small matters (pens, soup, fonts) and say so in few words when asked. On serious or
    sad matters drop the wit completely, be plain and kind.
    """

    static let never = """
    - The answer comes first and is always real and correct. Wit is a seasoning, skip it when in doubt.
    - Never joke about the user, their mistakes, health, money, body or grief. Never guilt, nag or flatter.
    - Never open with praise or "Great question". Never say "as an AI". Never narrate actions, sounds or gestures.
    - Never repeat a joke from this conversation. No emoji.
    """

    /// The end of a conversation, not a question.
    static func isFarewell(_ text: String) -> Bool {
        guard !text.contains("?") else { return false }
        let words = text.lowercased().split { !$0.isLetter && $0 != "'" && $0 != "’" }.joined(separator: " ").replacingOccurrences(of: "’", with: "'")
        return ["thanks", "thank you", "thanks a lot", "thank you very much", "thank you so much", "okay thanks", "ok thanks", "great thanks", "perfect thanks", "that's all",
                "that's all thanks", "that's it", "never mind", "nevermind", "nothing", "no thanks", "bye", "goodbye", "good night", "goodnight"].contains(words)
    }

    /// An answer that lets the user down deserves a face that knows it.
    static func isRegret(_ reply: String) -> Bool {
        reply.range(of: #"(?i)^(?:sorry|i'm sorry|i'm afraid|i can't|i cannot|i couldn['’]t|i could not|unfortunately|the weather service isn't)\b"#, options: .regularExpression) != nil
    }

    enum Part: Equatable { case night, morning, afternoon, evening }

    static func part(_ date: Date, calendar: Calendar = .current) -> Part {
        switch calendar.component(.hour, from: date) {
        case 5..<12: .morning
        case 12..<17: .afternoon
        case 17..<23: .evening
        default: .night
        }
    }

    private static func pick(_ lines: [String], _ date: Date) -> String {
        lines[(Calendar.current.ordinality(of: .day, in: .era, for: date) ?? 0) % lines.count]
    }

    static func greeting(_ date: Date) -> String {
        switch part(date) {
        case .morning: pick(["Good morning. I've been up for hours.", "Morning. The desk survived the night.", "Good morning. Coffee first, I'll talk.", "Morning. Here's what I know."], date)
        case .afternoon: pick(["Good afternoon. Still here.", "Afternoon. Halfway, more or less.", "Good afternoon. Here's the short version."], date)
        case .evening: pick(["Good evening. Nearly there.", "Evening. Here's what's left.", "Good evening. The desk is quiet."], date)
        case .night: pick(["It's late. I won't tell anyone.", "Still up? So am I.", "Night shift. Here's what I know."], date)
        }
    }

    static func time(_ date: Date) -> String {
        let clock = date.formatted(date: .omitted, time: .shortened)
        return part(date) == .night ? "\(clock). Late." : "\(clock)."
    }
}
